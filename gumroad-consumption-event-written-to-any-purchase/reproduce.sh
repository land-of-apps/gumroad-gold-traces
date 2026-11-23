#!/usr/bin/env bash
# Rebuild the three Gumroad revisions of this case (BASE, HEAD, and the local fix on top of HEAD)
# with the recording setup laid on top, run the download-page probe on BASE and HEAD, run the claim
# spec on HEAD (it fails) and on the fix (it passes), and compare the committed gold traces BASE
# against HEAD and HEAD against the fix. With RECORD=1, re-record the gold traces too. AGENT=0
# runs the probe with the agent disabled.
#
# Needs: git, Ruby 3.4.3 with bundler, Node 22 (for the AppMap skills), Docker (the project's
# docker/docker-compose-local.yml: MySQL 8, Redis, Elasticsearch, DynamoDB local, MinIO),
# the AppMap CLI (~/.appmap/bin/appmap or on PATH) and the AppMap skills (~/.appmap/skills or
# cloned beside this folder).
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="${REPO:-$HERE/repo}"
if [ -z "${SKILLS:-}" ]; then
  if [ -d "$HOME/.appmap/skills/appmap-review" ]; then SKILLS="$HOME/.appmap/skills"; else SKILLS="$HERE/../skills"; fi
fi
export PATH="$HOME/.appmap/bin:$PATH"
BASE=01223f018
HEAD_REV=e10f290ca
AGENT=${AGENT:-1}
PROBE=spec/gold_traces/download_page_purchase_id_probe_spec.rb
CLAIM=spec/gold_traces/download_page_writes_gold_trace_spec.rb
M="$SKILLS/appmap-gold-traces/assets/manage.mjs"

# every dependency checked by name before anything runs, so a missing tool is never read as a finding
for t in git ruby bundle node docker appmap; do command -v "$t" >/dev/null || { echo "environment: $t not on PATH"; exit 2; }; done
ruby -v | grep -q "3\.4\." || { echo "environment: Ruby 3.4 required, got $(ruby -v)"; exit 2; }
docker info >/dev/null 2>&1 || { echo "environment: Docker daemon not answering"; exit 2; }

if [ ! -d "$SKILLS/appmap-review" ]; then
  git clone --depth 1 https://github.com/getappmap/skills "$SKILLS"
fi
if [ ! -d "$REPO/.git" ]; then
  git clone https://github.com/antiwork/gumroad "$REPO"
fi

overlay() { # overlay <files/base|files/head|files/fix> onto the checkout, excluding the case's own evidence
  (cd "$HERE/$1" && find . -type f ! -path './gold_traces/evidence/*' ! -name '*.patch' -print0) \
    | (cd "$HERE/$1" && cpio -pdmu --quiet "$REPO")
  for p in setup-lines.patch Gemfile.lock.patch; do [ -f "$HERE/$1/$p" ] && git -C "$REPO" apply "$HERE/$1/$p"; done
  return 0
}
ADDED="appmap.yml Gemfile Gemfile.lock .gitignore .gitattributes AGENTS.md gold_traces spec/gold_traces app/controllers/concerns"
commit() { git add -A $ADDED; git -c user.name=goldtrace -c user.email=goldtrace@example.invalid commit -q -m "goldtrace: $1"; }

cd "$REPO"
git fetch -q origin "$HEAD_REV" "$BASE"

git checkout -q -B appmap-base "$BASE"
overlay files/base
commit "appmap setup, manifest, baseline and probe on BASE"

git checkout -q -B appmap-head "$HEAD_REV"
overlay files/head
commit "appmap setup, manifest, baseline and probe on HEAD"

# the fix is one file over HEAD's rig, plus the claim spec, its manifest entry and its blessed trace
git checkout -q -B appmap-fix appmap-head
overlay files/fix
commit "bind a consumption event's purchase to its url_redirect (local fix), claim spec and fix trace"

# the project's own services; the test database is prepared and seeded once, the specs run in transactions
docker compose -f docker/docker-compose-local.yml up -d
export RAILS_ENV=test DISABLE_SPRING=1
bundle install --quiet
npm install --silent
until bin/rails db:prepare >/dev/null 2>&1; do sleep 3; done
bin/rails db:seed >/dev/null 2>&1   # the shared Stripe merchant account the purchase factory needs
bin/rails js:export >/dev/null 2>&1 || true   # generated routes.js the Vite build and specs load
bin/vite build --mode=test >/dev/null
[ -e public/vite-test ] || ln -sfn vite-dev public/vite-test   # the test build lands in vite-dev on this Vite config

# the gem records in the test environment unless told not to, so the control sets APPMAP=false
record_env=(APPMAP=false)
[ "$AGENT" = 1 ] && record_env=(APPMAP=true APPMAP_DISPLAY_PARAMS=true APPMAP_RECORD_REQUESTS=false)
run_spec() { env "${record_env[@]}" bin/rspec "$1" 2>&1 | grep -v DEPRECATION | grep -E "^(no token|stranger|buyer|before|victim|events on|dispute access log|  [a-z_]+ .*consumption)|Failure/Error|Expected|examples," | sed 's/^[.F]*//' || true; }

for br in appmap-base appmap-head; do
  git checkout -q "$br"
  bundle install --quiet
  echo "== $br = $(git log -1 --format='%h %ci  %s' "$br^" | cut -c1-100)"
  echo "== $br: the probe (A: custom field, the PR's path. B: consumption events, the neighbour). Each request's outcome is printed before any assertion"
  rm -rf tmp/appmap
  run_spec "$PROBE"
  if [ "$AGENT" = 1 ]; then
    mkdir -p "gold_traces/evidence/probe-$br"
    find tmp/appmap -name 'Probe*.appmap.json' -print0 | xargs -0 appmap sanitize -o "gold_traces/evidence/probe-$br" >/dev/null
    echo "== $br: does the consumption-event write ever read url_redirects?"
    grep -l "url_redirects" "gold_traces/evidence/probe-$br"/*consumption*.appmap.json || echo "no url_redirects query in the probe B recording"
  fi
  if [ "${RECORD:-0}" = "1" ]; then
    echo "== $br: gold traces, recorded twice and checked for stability"
    node "$M" check --dir gold_traces --record 2>&1 | grep -v DEPRECATION | tail -4 || true
    for n in create_consumption_event! ConsumptionEvent "PurchaseCustomField" "ConsumptionAnalyticsController#create" "UrlRedirect.find"; do node "$M" covers --dir gold_traces --name "$n" | tail -1; done
  fi
done

echo "== the claim spec on HEAD (expected to fail: the event is written) and on the fix (expected to pass)"
git checkout -q appmap-head
git show appmap-fix:"$CLAIM" > "$CLAIM"
run_spec "$CLAIM"
git checkout -q -- "$CLAIM"
git checkout -q appmap-fix
bundle install --quiet
run_spec "$CLAIM"
if [ "${RECORD:-0}" = "1" ]; then
  echo "== appmap-fix: gold traces, recorded twice and checked for stability"
  node "$M" check --dir gold_traces --record 2>&1 | grep -v DEPRECATION | tail -4 || true
fi

echo "== compare the committed gold traces, BASE against HEAD, then HEAD against the fix"
node "$SKILLS/appmap-review/assets/review.mjs" compare --base appmap-base --head appmap-head --dir gold_traces
node "$SKILLS/appmap-review/assets/review.mjs" compare --base appmap-head --head appmap-fix --dir gold_traces

echo "Expected, probe A: BASE stores the stranger's custom-field value, HEAD refuses it (the PR's fix)."
echo "Expected, probe B (both sides): a stranger's own url_redirect id plus the victim's purchase_id, and the victim's url_redirect id with no login, both answer success=true,"
echo "the events land on the victim's purchase with the caller's event_type, platform and consumed_at, and appear in the dispute access log. The recording has no url_redirects query."
echo "Expected, claim: 1 failure on HEAD, 0 on the fix. The fix trace shows the request loading url_redirects and returning success=false with no INSERT."
echo "BASE against HEAD: 1 changed (the custom-field entry, the PR's own token check). HEAD against the fix: the consumption entry changed (url_redirects read) and the claim entry added."
echo "Interpret with $SKILLS/appmap-review/SKILL.md. The review written from it is $HERE/REVIEW.md, the claim $HERE/CLAIM.md."
