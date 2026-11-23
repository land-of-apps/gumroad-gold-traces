#!/usr/bin/env bash
# The rig and the probe are the control case's (same two commits, same probe file, scenario B is this
# finding). This runs the control's reproduce.sh and keeps only the token lines and the token trees.
# RECORD=1 and AGENT=0 pass through unchanged.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
CONTROL="$HERE/../controls/gumroad-closed-account-keeps-staff-flag"
export REPO="${REPO:-$HERE/repo}"

"$CONTROL/reproduce.sh" 2>&1 | grep -E "^== |probe B|Expected 200 to eq 401|examples,|HTTP (POST /users/deactivate|GET /internal/admin|POST /internal/admin)|AdminApiToken|admin_api_tokens|clear_team_member_flags|-> (200|401)|Traces:|Both:"

echo "Expected on both sides: probe B after closure whoami=200 users/info=200 email_in_body=true, whoami=401 only after revoke,"
echo "and in the trees AdminApiToken.authenticate -> active? true -> UPDATE admin_api_tokens SET last_used_at, expires_at -> 200 after the closure."
echo "The review written from it is $HERE/REVIEW.md."
