#!/usr/bin/env bash
# Rebuild the two Gumroad revisions with the recording setup laid on top, run the account-closure
# staff-flag probe on each, print what each request did and left behind, and compare the
# recordings. With RECORD=1, re-record the gold traces too. AGENT=0 runs the probe with the agent disabled.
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
HEAD_REV=c8daccf9dcb7cfe2866ae322cb0ae7346ca8d8ee
BASE="$HEAD_REV^"
AGENT=${AGENT:-1}
PROBE=spec/gold_traces/closed_staff_account_probe_spec.rb
M="$SKILLS/appmap-gold-traces/assets/manage.mjs"

# every dependency checked by name before anything runs, so a missing tool is never read as a finding
for t in git ruby bundle node docker appmap python3; do command -v "$t" >/dev/null || { echo "environment: $t not on PATH"; exit 2; }; done
ruby -v | grep -q "3\.4\." || { echo "environment: Ruby 3.4 required, got $(ruby -v)"; exit 2; }
docker info >/dev/null 2>&1 || { echo "environment: Docker daemon not answering"; exit 2; }

if [ ! -d "$SKILLS/appmap-review" ]; then
  git clone --depth 1 https://github.com/getappmap/skills "$SKILLS"
fi
if [ ! -d "$REPO/.git" ]; then
  git clone https://github.com/antiwork/gumroad "$REPO"
fi

overlay() { # overlay <files/base|files/head> onto the checkout, excluding the case's own evidence
  (cd "$HERE/$1" && find . -type f ! -path './gold_traces/evidence/*' ! -name '*.patch' -print0) \
    | (cd "$HERE/$1" && cpio -pdmu --quiet "$REPO")
  git -C "$REPO" apply "$HERE/$1/setup-lines.patch" "$HERE/$1/Gemfile.lock.patch"
}
ADDED="appmap.yml Gemfile Gemfile.lock .gitignore .gitattributes CLAUDE.md gold_traces spec/gold_traces"

cd "$REPO"
git fetch -q origin "$HEAD_REV"

git checkout -q -B appmap-base "$BASE"
overlay files/base
git add -A $ADDED
git -c user.name=goldtrace -c user.email=goldtrace@example.invalid \
  commit -q -m "goldtrace: appmap setup, manifest, baseline and probe on BASE"

git checkout -q -B appmap-head "$HEAD_REV"
overlay files/head
git add -A $ADDED
git -c user.name=goldtrace -c user.email=goldtrace@example.invalid \
  commit -q -m "goldtrace: appmap setup, manifest, baseline and probe on HEAD"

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

for br in appmap-base appmap-head; do
  git checkout -q "$br"
  bundle install --quiet
  echo "== $br = $(git log -1 --format='%h %ci  %s' "$br^" | cut -c1-100)"
  echo "== $br: the probe (3 failures on BASE, 1 on HEAD: the surviving admin API token); each request's outcome is logged before any assertion"
  rm -rf tmp/appmap
  env "${record_env[@]}" bin/rspec "$PROBE" 2>&1 | grep -v DEPRECATION | grep -E "probe |Failure/Error|Expected|examples," | sed 's/^[.F]*//' || true
  if [ "$AGENT" = 1 ]; then
    mkdir -p "gold_traces/evidence/probe-$br"
    find tmp/appmap -name 'Account_closure*.appmap.json' -print0 | xargs -0 appmap sanitize -o "gold_traces/evidence/probe-$br" >/dev/null
    python3 "$HERE/files/redact_cookies.py" "gold_traces/evidence/probe-$br"/*.appmap.json >/dev/null
    python3 "$HERE/files/tree.py" "gold_traces/evidence/probe-$br"/*.appmap.json | awk '!(/^ *SQL/ && seen[$0]++)'
  fi
  if [ "${RECORD:-0}" = "1" ]; then
    echo "== $br: gold traces, recorded twice and checked for stability"
    node "$M" check --dir gold_traces --record 2>&1 | grep -v DEPRECATION | tail -4 || true
    for n in "User#deactivate!" clear_team_member_flags GdprDataErasureService require_admin "AdminApiToken.authenticate" can_impersonate; do node "$M" covers --dir gold_traces --name "$n" | tail -1; done
  fi
done

echo "== compare the committed gold traces, BASE against HEAD"
git checkout -q appmap-head
node "$SKILLS/appmap-review/assets/review.mjs" compare --base appmap-base --head appmap-head --dir gold_traces

echo "Expected: gold traces 0 changed, no baseline reaches User#deactivate!, clear_team_member_flags, GdprDataErasureService, require_admin, AdminApiToken.authenticate or can_impersonate."
echo "BASE probe: after POST /users/deactivate every row keeps team_member=true; the Gumroad account's member is still admitted to GET /admin/impersonate (302 /products, Redis written); GDPR erasure leaves the flag."
echo "HEAD probe: deactivate! runs clear_team_member_flags! (one UPDATE users SET flags per affected row); the member is refused (302 /, no Redis write); the unrelated staff user is still admitted; erasure clears the flag."
echo "Both: the admin API token issued before closure answers whoami and users/info 200 after closure until POST /internal/admin/auth/revoke (401 after)."
echo "Interpret with $SKILLS/appmap-review/SKILL.md. The review written from it is $HERE/REVIEW.md."
