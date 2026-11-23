#!/usr/bin/env bash
# Chain for this case on an already rigged Gumroad checkout ($REPO with branch appmap-head-8176 at
# 9c751b19a plus the AppMap config and gold_traces commits): the claim spec on HEAD (expected to fail on
# the admin re-submit example), the local fix applied on a branch of HEAD, the claim spec again (expected
# to pass), and with RECORD=1 the fix traces recorded twice, checked for stability and compared against
# HEAD. AGENT=0 runs the claim spec with the AppMap gem disabled. BASE=1 first runs the same spec on BASE
# aba151933, where the Settings example fails as well (the PR's own bug) and the admin example fails the same way.
# Rig recipe (containers, PATH, db:seed trap, vite test build): ../gumroad-consumption-event-written-to-any-purchase/README.md.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
export REPO="${REPO:-$HERE/repo}"
if [ -d "$HOME/.claude/skills/appmap-review" ]; then SKILLS="$HOME/.claude/skills"; else SKILLS="$HERE/../skills"; fi
M="$SKILLS/appmap-gold-traces/assets/manage.mjs"
CLAIM=spec/gold_traces/pending_email_change_gold_trace_spec.rb
AGENT="${AGENT:-1}"

cd "$REPO"
export RAILS_ENV=test DISABLE_SPRING=1
export PATH="$HOME/.appmap/bin:$PATH"
record_env=(APPMAP=false)
[ "$AGENT" = 1 ] && record_env=(APPMAP=true APPMAP_DISPLAY_PARAMS=true APPMAP_RECORD_REQUESTS=false)
run_claim() { env "${record_env[@]}" bin/rspec "$CLAIM" 2>&1 | grep -v DEPRECATION | grep -E "Failure/Error|Expected|examples," || true; }

if [ "${BASE:-0}" = "1" ]; then
  echo "== 0: the probe on BASE (aba151933): expected 2 of 3 to fail, Settings (the PR's bug) and admin re-submit"
  git checkout -q aba151933 2>/dev/null || git checkout -q appmap-base-8176
  cp "$HERE/files/fix/$CLAIM" "$CLAIM"; run_claim
  git checkout -q -- "$CLAIM" 2>/dev/null || rm -f "$CLAIM"
fi

git checkout -q appmap-head-8176
echo "== 1: claim spec on HEAD ($(git rev-parse --short HEAD)), expected to FAIL on the admin re-submit example only"
cp "$HERE/files/fix/$CLAIM" "$CLAIM"; run_claim

echo "== 2: the local fix on branch appmap-fix-8176 (files/fix/fix.patch), claim spec expected to PASS"
git checkout -q -B appmap-fix-8176 appmap-head-8176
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
  mkdir -p gold_traces/evidence/fix && cp gold_traces/baseline/appmaps/rspec/Pending_email_change*.appmap.json gold_traces/evidence/fix/
  python3 "$HERE/files/redact_cookies.py" gold_traces/evidence/fix/*.appmap.json >/dev/null   # array set-cookie values survive appmap sanitize (getappmap/appmap-js#2404)
  python3 "$HERE/files/fixtree.py" "Api::Internal::Admin::UsersController#update_email|Settings::MainController#update|Devise|Confirm" "UPDATE .users.|confirmation_token" gold_traces/evidence/fix/Pending_email_change*.appmap.json
  node "$SKILLS/appmap-review/assets/review.mjs" compare --base appmap-head-8176 --head appmap-fix-8176 --dir gold_traces 2>&1 | grep -E "Traces:|SQL:|new |changed " || true
fi

echo 'Expected: step 1 fails 1 of 3 (admin re-submit): "Expected \"<generated token>\" to eq \"existing-token\"", "Expected nil to eq \"Your account has been successfully confirmed!\"", "Expected \"test@example.com\" to eq \"new@example.com\""; step 2 passes 3 examples, 0 failures; the fix tree shows update_email with no Devise.friendly_token and no UPDATE users SET confirmation_token, and the confirmation GET updating email; the different-address example still rotates the token.'
echo "The committed run of this script's outputs is in $HERE/files/evidence."
