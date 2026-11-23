#!/usr/bin/env bash
# Chain for this case on an already rigged Gumroad checkout ($REPO with branch appmap-head-8157 at
# 34b2b79e4 plus the AppMap config and gold_traces commits): the claim spec on HEAD (expected to fail on
# the error_description and async-state examples), the local fix applied on a branch of HEAD, the claim spec again (expected
# to pass), and with RECORD=1 the fix traces recorded twice, checked for stability and compared against
# HEAD. AGENT=0 runs the claim spec with the AppMap gem disabled. BASE=1 first runs the same spec on BASE
# 99be1a694, where the bare request fails as well (the PR's own 500) and the other two fail the same way.
# Rig recipe (containers, PATH, db:seed trap, vite test build): ../gumroad-consumption-event-written-to-any-purchase/README.md.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
export REPO="${REPO:-$HERE/repo}"
if [ -d "$HOME/.claude/skills/appmap-review" ]; then SKILLS="$HOME/.claude/skills"; else SKILLS="$HERE/../skills"; fi
M="$SKILLS/appmap-gold-traces/assets/manage.mjs"
CLAIM=spec/gold_traces/oauth_failure_without_strategy_gold_trace_spec.rb
AGENT="${AGENT:-1}"

cd "$REPO"
export RAILS_ENV=test DISABLE_SPRING=1
export PATH="$HOME/.appmap/bin:$PATH"
record_env=(APPMAP=false)
[ "$AGENT" = 1 ] && record_env=(APPMAP=true APPMAP_DISPLAY_PARAMS=true APPMAP_RECORD_REQUESTS=false)
run_claim() { env "${record_env[@]}" bin/rspec "$CLAIM" 2>&1 | grep -v DEPRECATION | grep -E "Failure/Error|Expected|examples," || true; }

if [ "${BASE:-0}" = "1" ]; then
  echo "== 0: the probe on BASE (99be1a694): expected 3 of 4 to fail: the bare request (the PR's 500), error_description, async state"
  git checkout -q 99be1a694 2>/dev/null || git checkout -q appmap-base-8157
  cp "$HERE/files/fix/$CLAIM" "$CLAIM"; run_claim
  git checkout -q -- "$CLAIM" 2>/dev/null || rm -f "$CLAIM"
fi

git checkout -q appmap-head-8157
echo "== 1: claim spec on HEAD ($(git rev-parse --short HEAD)), expected to FAIL on the error_description and async-state examples"
cp "$HERE/files/fix/$CLAIM" "$CLAIM"; run_claim

echo "== 2: the local fix on branch appmap-fix-8157 (files/fix/fix.patch), claim spec expected to PASS"
git checkout -q -B appmap-fix-8157 appmap-head-8157
git apply "$HERE/files/fix/fix.patch"
cp "$HERE/files/fix/gold_traces/manifest.yaml" gold_traces/manifest.yaml
git add -A app spec/gold_traces gold_traces/manifest.yaml
git -c user.name=goldtrace -c user.email=goldtrace@example.invalid commit -q -m "goldtrace: local fix and claim spec (not for upstream)"
run_claim

if [ "${RECORD:-0}" = "1" ]; then
  echo "== 3: fix traces, recorded twice and checked for stability, then compared against HEAD"
  node "$M" update --dir gold_traces --record 2>&1 | grep -v DEPRECATION | tail -3 || true
  node "$M" check --dir gold_traces --record 2>&1 | grep -v DEPRECATION | tail -2 || true
  git add -A gold_traces && git -c user.name=goldtrace -c user.email=goldtrace@example.invalid commit -q -m "goldtrace: fix traces" || true
  mkdir -p gold_traces/evidence/fix && cp gold_traces/baseline/appmaps/rspec/OAuth_failure_route*.appmap.json gold_traces/evidence/fix/
  python3 "$HERE/files/redact_cookies.py" gold_traces/evidence/fix/*.appmap.json >/dev/null   # array set-cookie values survive appmap sanitize (getappmap/appmap-js#2404)
  python3 "$HERE/files/fixtree.py" "OmniauthCallbacksController|redirect_to|render_to_body|flash" "SELECT|UPDATE|INSERT" gold_traces/evidence/fix/OAuth_failure_route*.appmap.json
  node "$SKILLS/appmap-review/assets/review.mjs" compare --base appmap-head-8157 --head appmap-fix-8157 --dir gold_traces 2>&1 | grep -E "Traces:|SQL:|new |changed " || true
fi

echo 'Expected: step 1 fails 2 of 4: "Expected response to be a redirect to <http://127.0.0.1/login> but was a redirect to <http://127.0.0.1/settings/payments>", "Expected \"Your payouts are on hold until you verify at evil.example\" to be nil", and "Expected response to be a <3XX: redirect>, but was a <200: OK>" for the async state; step 2 passes 4 examples, 0 failures; the fix tree shows every strategy-less request ending in redirect_to -> 302 with no render_to_body, and the Stripe example still redirecting to /settings/payments.'
echo "The committed run of this script's outputs is in $HERE/files/evidence."
