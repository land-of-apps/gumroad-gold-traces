#!/usr/bin/env bash
# The rig and the probe are the control case's (same two commits, same probe file, scenario B is this
# finding). This runs the control's reproduce.sh and keeps only the OAuth token lines. RECORD=1 and
# AGENT=0 pass through unchanged.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
CONTROL="$HERE/../controls/gumroad-closure-blocked-by-invalid-owned-record"
export REPO="${REPO:-$HERE/repo}"

"$CONTROL/reproduce.sh" 2>&1 | grep -E "^== |^close:|GET /api/v2/(user|products|sales)|token still usable|examples,|HTTP GET /api/v2|OauthApplication|Doorkeeper|access_tokens|invalidate_active_sessions|-> 200|Traces:|Expected, B"

echo "Expected: on HEAD (and on BASE once the closure succeeds) the token issued before closure answers"
echo "GET /api/v2/user 200 with name and email, /products 200, /sales 200, and token still usable=true:"
echo "invalidate_active_sessions! revokes only the mobile application's tokens. The review written from it is $HERE/REVIEW.md."
