#!/usr/bin/env bash
# Chain for this case on an already rigged Gumroad checkout ($REPO with branch appmap-head at
# 195a7a961 plus the AppMap config and gold_traces commits): the claim spec on HEAD (expected to
# fail on the two finding examples), the local fix applied on a branch of HEAD, the claim spec again
# (expected to pass), and with RECORD=1 the fix traces recorded twice, checked for stability and
# compared against HEAD. AGENT=0 runs the claim specs with the AppMap gem disabled.
# Rig recipe (containers, PATH, db:seed trap): ../gumroad-consumption-event-written-to-any-purchase/README.md.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
export REPO="${REPO:-$HERE/repo}"
if [ -d "$HOME/.appmap/skills/appmap-review" ]; then SKILLS="$HOME/.appmap/skills"; else SKILLS="$HERE/../skills"; fi
M="$SKILLS/appmap-gold-traces/assets/manage.mjs"
CLAIM=spec/gold_traces/product_sections_dashboard_gold_trace_spec.rb
AGENT="${AGENT:-1}"

cd "$REPO"
export RAILS_ENV=test DISABLE_SPRING=1
export PATH="$HOME/.appmap/bin:$PATH"
git checkout -q appmap-head
record_env=(APPMAP=false)
[ "$AGENT" = 1 ] && record_env=(APPMAP=true APPMAP_DISPLAY_PARAMS=true APPMAP_RECORD_REQUESTS=false)

echo "== 1: claim spec on HEAD ($(git rev-parse --short HEAD)), expected to FAIL on the foreign-id and bad-id examples"
cp "$HERE/files/fix/$CLAIM" "$CLAIM"
env "${record_env[@]}" bin/rspec "$CLAIM" 2>&1 | grep -v DEPRECATION | grep -E "Failure/Error|expected|Expected|examples," || true

echo "== 2: the local fix on branch appmap-fix (files/fix/fix.patch), claim spec expected to PASS"
git checkout -q -B appmap-fix appmap-head
git apply "$HERE/files/fix/fix.patch"
cp "$HERE/files/fix/gold_traces/manifest.yaml" gold_traces/manifest.yaml
git add -A app spec/gold_traces gold_traces/manifest.yaml
git -c user.name=goldtrace -c user.email=goldtrace@example.invalid commit -q -m "goldtrace: local fix and claim spec (not for upstream)"
env "${record_env[@]}" bin/rspec "$CLAIM" 2>&1 | grep -v DEPRECATION | grep -E "Failure/Error|expected|Expected|examples," || true

if [ "${RECORD:-0}" = "1" ]; then
  echo "== 3: fix traces, recorded twice and checked for stability, then compared against HEAD"
  node "$M" update --dir gold_traces --record 2>&1 | grep -v DEPRECATION | tail -4 || true
  node "$M" check --dir gold_traces --record 2>&1 | grep -v DEPRECATION | tail -2 || true
  git add -A gold_traces && git -c user.name=goldtrace -c user.email=goldtrace@example.invalid commit -q -m "goldtrace: fix traces" || true
  mkdir -p gold_traces/evidence/fix && cp gold_traces/baseline/appmaps/rspec/Gold_trace_product_sections*.appmap.json gold_traces/evidence/fix/
  python3 "$HERE/files/redact_cookies.py" gold_traces/evidence/fix/*.appmap.json >/dev/null   # array set-cookie values survive appmap sanitize (getappmap/appmap-js#2404)
  python3 "$HERE/files/fixtree.py" "LinksController#update_sections|ObfuscateIds.decrypt|Link#sections=" "seller_profile_sections|DELETE|UPDATE .links.|FOR UPDATE" gold_traces/evidence/fix/Gold_trace_*.appmap.json | grep -v "prices"
  node "$SKILLS/appmap-review/assets/review.mjs" compare --base appmap-head --head appmap-fix --dir gold_traces 2>&1 | grep -E "Traces:|SQL:|new |changed " || true
fi

echo 'Expected: step 1 fails 2 of 3 with "Expected [<id>] not to include <id>" / "Expected [nil] not to include nil" and "Expected 0 to eq 2"; step 2 passes 3 examples, 0 failures; the fix tree shows SELECT seller_profile_sections.id ... FOR UPDATE then -> 422 with no UPDATE links and no DELETE on the two finding examples, and the reorder example still -> 204.'
echo "The committed run of this script's outputs is in $HERE/files/evidence (claim-on-head.txt, claim-on-fix-noagent.txt, fix-tree.txt, gold-update-fix.txt, gold-check-fix.txt, compare-head-fix.log)."
