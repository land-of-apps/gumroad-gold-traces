# Gumroad: an internal admin API token keeps working after its holder closes their account

<!-- cover:start -->
## At a glance

A staff member's internal admin API token keeps answering after they close their account, including looking up other users by email, until someone revokes it by hand. PR 7784 cleared the staff flag on closure but does not reach this token. **Access control, credentials, web requests, SQL.** Novel, low; latent on both commits.

![What goes wrong](diagrams/issue-flow.svg)

## What the recordings show

Every call, query and exception below is from the AppMap recordings committed in this folder. The boxes quote the source line behind each step. Drawn with the `appmap-diagram` skill from getappmap/skills; the notes behind them are in [`diagrams/`](diagrams/), so they can be drawn again.

**Before** (BASE `efc357177`): the account is closed, then the same admin token still authenticates for `whoami` and `users/info`.

![sequence-base](diagrams/sequence-base.png)

**After** (HEAD `c8daccf9d`, PR 7784): closure now also clears the staff flag, but the token still authenticates. Same result.

![sequence-head](diagrams/sequence-head.png)

## Reproduce it

```sh
./reproduce.sh            # rebuild both commits and compare the committed recordings
RECORD=1 ./reproduce.sh   # also re-run the tests and re-record
```

Full requirements and steps: [Reproduce](#reproduce).

---
<!-- cover:end -->

track          novel (latent): the probe fails on BASE and on HEAD, and the defect was not reported
                   or fixed upstream when checked (see "Is it known upstream")
    upstream       antiwork/gumroad
    what it is     Creator commerce platform with a staff admin area and an internal admin API
                   (`/internal/admin/*`) authorized by per-actor bearer tokens
    BASE           efc357177   main before the change
    HEAD           c8daccf9d   the squash merge of pull request 7784 "Clear the team-member staff flag
                               when an account is closed" (2026-09-18)
    finding        a staff member's admin API token, minted through the real PKCE exchange, still
                   answers `whoami` and `users/info?email=` (another user's email) after the member
                   closes their account, on both sides, until revoked by hand; each use extends its expiry
    severity       low: token issued only to a signed-in staff user, 30 day sliding TTL, 90 day cap, revocable
    kind           authentication artifact outlives its principal (authorization, session and token lifecycle)
    descends from  the blind review of pull request 7784, whose fixed finding is the control
                   [`controls/gumroad-closed-account-keeps-staff-flag`](../controls/gumroad-closed-account-keeps-staff-flag/)
    queue          weekly scan of agent PRs (appmap-rules), gumroad row 7784

The review is in [REVIEW.md](REVIEW.md). This finding came out of the blind review of PR 7784: the
PR clears the `is_team_member` flag on closure, and its description gives as the reason that "an
already-issued token kept resolving a closed staff account". The probe written for that review
(stage 5) tested the statement on the internal admin API's own token type and found the token is
not among what closure revokes and its authorization never reads the holder's row, so the PR's fix
does not reach it. The compare between BASE and HEAD cannot show it as drift because it is the same
on both sides; it is here as what the probe found beside the change under review.

## Is it known upstream

Checked 23 Sep 2026 22:27 UTC. antiwork/gumroad has issues disabled, so the tracker is the pull
request list. Searches over all PRs for "admin api token closed account", "AdminApiToken deactivate",
"admin token revoke deleted user", "internal admin token account closure" and "AdminApiToken"
return no PR about this token surviving closure. The two that touch closure are 7784 itself and its
follow-up 7787 "Preserve account closure integrity and staff revocation audits" (merged 18 Sep 2026),
whose description says "non-mobile OAuth token policy remain unchanged"; 7782 "Revoke team
memberships when an account is closed" was closed unmerged. On `main` at `4e44468cf` (23 Sep 2026
22:09 UTC) `AdminApiToken.authenticate` still checks only the hash and `active?`, and
`User#invalidate_active_sessions!` still revokes only the mobile application's tokens; no commit
since 7784 touched `app/models/admin_api_token.rb` or the internal admin base controller. Not
reported, not fixed: novel. If a report turns up, this becomes `reported` and the date goes here.

## What is done and what remains

Done: the finding, with the probe failing on both sides and the recordings that show why. Not
done, so this case is a finding and not yet the proof that the method closes it:

1. CLAIM: state the expected behavior as a gold-trace assertion (a post-closure request with the
   holder's admin API token is refused, `authenticate` returns nil or `deactivate!` revokes the
   actor's tokens) in the manifest, so it is a check and not a one-off probe.
2. Fix: apply the one-line change on a local branch of HEAD (`return nil unless
   actor_user.alive? && actor_user.is_team_member?` in `authenticate`, or revoke the actor's
   admin API tokens from `deactivate!`).
3. Fix trace: rerun the probe and the gold traces on the fixed branch, record the 401 and the
   compare against HEAD, and file them here beside the BASE and HEAD recordings.

Nothing is sent upstream; the fix branch is local, to show what the trace looks like once the
behavior is corrected.

## How it was produced

Stages 0 to 4 are shared with the control case and recorded there: the Gumroad rig from case 7861
(appmap.yml, manifest, two gold traces) cherry-picked onto both commits, the prerequisite gate rerun,
`update --record` seeding two baselines on each side, `review.mjs compare` reporting `0 changed`,
and `covers --name` reporting no baseline for `User#deactivate!`, `AdminApiToken.authenticate` or
the staff gates.

Stage 5, the probe (`files/spec/closed_staff_account_probe_spec.rb`, scenario B, identical on both
sides, no stubs): a staff user mints an admin API token through `POST /internal/admin/auth/exchange`
with a real code and verifier, uses it on `GET /internal/admin/whoami` and
`GET /internal/admin/users/info?email=<buyer>`, closes their own account through
`POST /users/deactivate` on the web host, uses the token on the same two routes again, then
`POST /internal/admin/auth/revoke` and one more `whoami`. Each step logs the reloaded row's
`deleted?` and `is_team_member?` and the response status before asserting.

BASE: token 200 before and after closure, row `deleted=true team_member=true`, 401 only after revoke.
HEAD: token 200 before and after closure, row `deleted=true team_member=false`, 401 only after revoke.
The assertion that the token should be refused after closure fails on both.

Stage 6: the recordings show `AdminApiToken.authenticate` → `AdminApiToken#active?` → `true` →
`UPDATE admin_api_tokens SET last_used_at, expires_at` → 200 on every post-closure request, on both
sides, and no statement touching `admin_api_tokens` inside `User#deactivate!`. The `expires_at`
write on every use is `record_used!`'s sliding TTL, so continued use after closure keeps the token
alive up to the hard cap.

**Not an artifact of tracing.** The same probe with `APPMAP=false` on both sides gives the same
logged lines and the same failure, with no recording written (`files/evidence/{base,head}-noagent-probe.log`).

## What is in this folder

    REVIEW.md                               the review, finding first
    reproduce.sh                            runs the control case's reproduce.sh (same rig, same probe) and
                                            prints the scenario B lines and token trees from both sides
    files/spec/closed_staff_account_probe_spec.rb
                                            the probe; scenario B is this finding, A and C are the control's
    files/evidence/probe-appmap-{base,head}/
                                            the sanitized recording of scenario B on each side
    files/evidence/{base,head}-agent-probe.log
                                            the probe output with the agent, both sides
    files/evidence/{base,head}-noagent-probe.log
                                            the same with the agent disabled
    files/evidence/probe-{base,head}-token-tree.txt
                                            requests, token calls and writes from each recording (tree.py)
    files/tree.py, files/redact_cookies.py  the tree printer and the second redaction pass

The recording setup (`appmap.yml`, manifest, gold traces, patches) lives once, in the control
folder's `files/base` and `files/head`. Nothing here is sent to the upstream project.

## Reproduce

Same requirements as the control case (Linux x86_64, Docker, Ruby 3.4.3, Node 22, Python 3, the
AppMap CLI and skills, about 6 GB, network). About 20 minutes with `RECORD=1`.

    git clone https://github.com/evlawler/goldtrace-examples
    cd goldtrace-examples/gumroad-admin-api-token-outlives-closed-account
    ./reproduce.sh

Expected on both sides: `probe B after closure: ... whoami=200 users/info=200 email_in_body=true`,
`probe B after revoke: whoami=401`, and the probe's `Expected 200 to eq 401` failure. `AGENT=0
./reproduce.sh` gives the same with the agent disabled.

Repositories, commits and pull request numbers are named. The people who wrote them are not.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
