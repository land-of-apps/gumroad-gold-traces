#!/usr/bin/env bash
# Chain for this case on an already rigged Gumroad checkout ($REPO with branch appmap-head-8162 at
# 9d933df8b plus the AppMap config and gold_traces commits): the claim spec on HEAD (expected to fail
# on the two finding examples), the local fix applied on a branch of HEAD, the claim spec again
# (expected to pass), and with RECORD=1 the fix traces recorded twice, checked for stability and
# compared against HEAD. AGENT=0 runs the claim spec with the AppMap gem disabled. BASE=1 first shows
# the probe cannot be set up on BASE 3f67d3783 (the permalink collision is refused there).
# Rig recipe (containers, PATH, db:seed trap): ../gumroad-consumption-event-written-to-any-purchase/README.md.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
export REPO="${REPO:-$HERE/repo}"
if [ -d "$HOME/.appmap/skills/appmap-review" ]; then SKILLS="$HOME/.appmap/skills"; else SKILLS="$HERE/../skills"; fi
M="$SKILLS/appmap-gold-traces/assets/manage.mjs"
CLAIM=spec/gold_traces/api_product_by_reused_permalink_gold_trace_spec.rb
AGENT="${AGENT:-1}"

cd "$REPO"
export RAILS_ENV=test DISABLE_SPRING=1
export PATH="$HOME/.appmap/bin:$PATH"
record_env=(APPMAP=false)
[ "$AGENT" = 1 ] && record_env=(APPMAP=true APPMAP_DISPLAY_PARAMS=true APPMAP_RECORD_REQUESTS=false)

if [ "${BASE:-0}" = "1" ]; then
  echo "== 0: the probe on BASE (3f67d3783): expected 'Custom permalink is already used' in every example's setup, the collision cannot exist"
  git checkout -q 3f67d3783 2>/dev/null || git checkout -q appmap-base-8162
  cp "$HERE/files/fix/$CLAIM" "$CLAIM"
  env "${record_env[@]}" bin/rspec "$CLAIM" 2>&1 | grep -v DEPRECATION | grep -E "Validation failed|examples," || true
  git checkout -q -- "$CLAIM" 2>/dev/null || rm -f "$CLAIM"
fi

git checkout -q appmap-head-8162
echo "== 1: claim spec on HEAD ($(git rev-parse --short HEAD)), expected to FAIL on the reused-slug GET and PUT examples"
cp "$HERE/files/fix/$CLAIM" "$CLAIM"
env "${record_env[@]}" bin/rspec "$CLAIM" 2>&1 | grep -v DEPRECATION | grep -E "Failure/Error|Expected|examples," || true

echo "== 2: the local fix on branch appmap-fix-8162 (files/fix/fix.patch), claim spec expected to PASS"
git checkout -q -B appmap-fix-8162 appmap-head-8162
git apply "$HERE/files/fix/fix.patch"
cp "$HERE/files/fix/gold_traces/manifest.yaml" gold_traces/manifest.yaml
git add -A app spec/gold_traces gold_traces/manifest.yaml
git -c user.name=goldtrace -c user.email=goldtrace@example.invalid commit -q -m "goldtrace: local fix and claim spec (not for upstream)"
env "${record_env[@]}" bin/rspec "$CLAIM" 2>&1 | grep -v DEPRECATION | grep -E "Failure/Error|Expected|examples," || true

if [ "${RECORD:-0}" = "1" ]; then
  echo "== 3: fix traces, recorded twice and checked for stability, then compared against HEAD"
  node "$M" update --dir gold_traces --record 2>&1 | grep -v DEPRECATION | tail -3 || true
  node "$M" check --dir gold_traces --record 2>&1 | grep -v DEPRECATION | tail -2 || true
  git add -A gold_traces && git -c user.name=goldtrace -c user.email=goldtrace@example.invalid commit -q -m "goldtrace: fix traces" || true
  mkdir -p gold_traces/evidence/fix && cp gold_traces/baseline/appmaps/rspec/Products_API_by_a_reused_slug*.appmap.json gold_traces/evidence/fix/
  python3 "$HERE/files/redact_cookies.py" gold_traces/evidence/fix/*.appmap.json >/dev/null   # array set-cookie values survive appmap sanitize (getappmap/appmap-js#2404)
  python3 "$HERE/files/fixtree.py" "Api::V2::LinksController#(show|update)" "FROM .links.|UPDATE .links." gold_traces/evidence/fix/Products_API_*.appmap.json
  node "$SKILLS/appmap-review/assets/review.mjs" compare --base appmap-head-8162 --head appmap-fix-8162 --dir gold_traces 2>&1 | grep -E "Traces:|SQL:|new |changed " || true
fi

echo 'Expected: step 1 fails 2 of 3 with "Expected <deleted external id> to eq <live external id>", "Expected \"Old course\" to eq \"New course\"", "Expected \"New course\" to eq \"Renamed course\"", "Expected \"Renamed course\" to eq \"Old course\""; step 2 passes 3 examples, 0 failures; the fix tree shows the links read carrying deleted_at IS ? AND (unique_permalink = ? OR custom_permalink = ?) before Api::V2::LinksController#show/update, and the UPDATE landing on the live row; the external-id example is unchanged.'
echo "The committed run of this script's outputs is in $HERE/files/evidence (claim-on-head.txt, claim-on-fix-noagent.txt, probe-on-base.txt, fix-tree.txt, gold-update-fix.txt, gold-check-fix.txt, compare-head-fix.log, api-links-spec-on-fix.txt)."
