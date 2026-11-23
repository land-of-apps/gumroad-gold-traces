#!/usr/bin/env bash
# Rebuild the two Gumroad revisions with the recording setup laid on top, run the probe on
# each, print what the refund left in the database, and compare the recordings.
# With RECORD=1, re-record the gold traces too. AGENT=0 runs the probe with the agent disabled.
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
BASE=7ec34b44b
HEAD_REV=b3a957a6675fbea303ea1ac8ef556530450c02ca
AGENT=${AGENT:-1}
PROBE=spec/gold_traces/refund_unmarked_purchase_probe_spec.rb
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

overlay() { # overlay <files/base|files/head> onto the checkout, excluding the case's own evidence
  (cd "$HERE/$1" && find . -type f ! -path './gold_traces/evidence/*' ! -name Gemfile.lock.patch -print0) \
    | (cd "$HERE/$1" && cpio -pdmu --quiet "$REPO")
  git -C "$REPO" apply "$HERE/$1/Gemfile.lock.patch"
}
ADDED="appmap.yml Gemfile Gemfile.lock .gitignore .gitattributes gold_traces spec/gold_traces"

cd "$REPO"
git fetch -q origin "$BASE" "$HEAD_REV"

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

# the project's own services; the test database is prepared once, the specs run in transactions
docker compose -f docker/docker-compose-local.yml up -d
export RAILS_ENV=test DISABLE_SPRING=1
bundle install --quiet
npm install --silent
until bin/rails db:prepare >/dev/null 2>&1; do sleep 3; done
bin/rails js:export >/dev/null 2>&1 || true   # generated routes.js the Vite build and specs load
npx vite build --mode=development >/dev/null

# the gem records in the test environment unless told not to, so the control sets APPMAP=false
record_env=(APPMAP=false)
[ "$AGENT" = 1 ] && record_env=(APPMAP=true APPMAP_DISPLAY_PARAMS=true APPMAP_RECORD_REQUESTS=false)

for br in appmap-base appmap-head; do
  git checkout -q "$br"
  bundle install --quiet
  echo "== $br = $(git log -1 --format='%h %ci  %s' "$br^" | cut -c1-100)"
  echo "== $br: real request answered by the app (the license lookup gold trace runs a request spec)"
  echo "== $br: the probe (1 failure on BASE, 0 on HEAD)"
  rm -rf tmp/appmap
  env "${record_env[@]}" bin/rspec "$PROBE" 2>&1 | grep -v DEPRECATION | grep -A5 "Failure/Error\|examples," || true
  echo "== $br: what the refund left in MySQL, read before any assertion"
  grep "probe persisted state" log/test.log | tail -1
  if [ "$AGENT" = 1 ]; then
    mkdir -p "gold_traces/evidence/probe-$br"
    find tmp/appmap -name 'Probe*.appmap.json' -print0 | xargs -0 appmap sanitize -o "gold_traces/evidence/probe-$br" >/dev/null
    python3 "$HERE/files/tree.py" "gold_traces/evidence/probe-$br"/*.appmap.json | tail -40
  fi
  if [ "${RECORD:-0}" = "1" ]; then
    echo "== $br: gold traces, recorded twice and checked for stability (a first run on a fresh worktree may warm up; rerun once)"
    node "$M" check --dir gold_traces --record 2>&1 | grep -v DEPRECATION | tail -4 || true
  fi
done

echo "== compare the committed gold traces, BASE against HEAD"
git checkout -q appmap-head
node "$SKILLS/appmap-review/assets/review.mjs" compare --base appmap-base --head appmap-head --dir gold_traces

if [ "$AGENT" = 1 ]; then
  echo "== compare the probe recording itself, BASE against HEAD"
  P=Probe_refund_of_a_purchase_never_marked_successful_refunds_and_debits_the_seller_s_unpaid_balance.appmap.json
  node "$SKILLS/appmap-review/assets/review.mjs" compare \
    --base-appmap "gold_traces/evidence/probe-appmap-base/$P" \
    --head-appmap "gold_traces/evidence/probe-appmap-head/$P" \
    --name "refund of a purchase never marked successful" --base appmap-base --head appmap-head \
    --workspace "${TMPDIR:-/tmp}/appmap-review-probe"
fi

echo "Expected: gold traces 0 changed. BASE probe: NoMethodError at balance_transaction.rb:268, stripe_refunded false, 0 refund rows, balance 200, tree ending in ROLLBACK TO SAVEPOINT. HEAD: 0 failures, true, 1, 1, 183."
echo "Interpret with $SKILLS/appmap-review/SKILL.md. The review written from it is $HERE/REVIEW.md."
