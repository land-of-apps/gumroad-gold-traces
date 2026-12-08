# Gumroad: a third-party OAuth token keeps working after the seller closes the account

<!-- cover:start -->
## At a glance

After a seller closes their Gumroad account, access tokens they gave third-party apps keep working: the closed account's name, email, products and sales stay readable through the public API. Closure revokes only the mobile app's tokens. **Access control, credentials, web requests, SQL.** Novel, latent on both commits.

![What goes wrong](diagrams/issue-flow.svg)

## What the recordings show

Every call, query and exception below is from the AppMap recordings committed in this folder. The boxes quote the source line behind each step. Drawn with the `appmap-diagram` skill from getappmap/skills; the notes behind them are in [`diagrams/`](diagrams/), so they can be drawn again.

**Before** (BASE `63561f5c4`): after closure, the app's old token still authenticates.

![sequence-base](diagrams/sequence-base.png)

**After** (HEAD `eb57d3de6`, PRs 7889 and 7892): unchanged. Closure now completes for more sellers, and their tokens still work afterwards.

![sequence-head](diagrams/sequence-head.png)

## Reproduce it

```sh
./reproduce.sh            # rebuild both commits and compare the committed recordings
RECORD=1 ./reproduce.sh   # also re-run the tests and re-record
```

---
<!-- cover:end -->

track          novel (latent): the code is the same on BASE and HEAD, the defect was not reported or
                   fixed upstream when checked (see "Is it known upstream")
    upstream       antiwork/gumroad
    what it is     Creator commerce platform with a public API (`/api/v2/*`) authorized by Doorkeeper
                   OAuth tokens that third-party applications hold on a seller's behalf
    BASE           63561f5c4   main before pull request 7889
    HEAD           eb57d3de6   main after pull requests 7889 and 7892 (22 Sep 2026), closure completes
    finding        after the seller closes the account through POST /users/deactivate, an access token
                   issued earlier to a third-party application still answers `GET /api/v2/user` (name,
                   email, user id), `/api/v2/products` and `/api/v2/sales`, and is never revoked
    severity       medium: the closed account's identity and sales remain readable by every application
                   the seller ever authorized, for the token's lifetime, with nothing the seller can do
                   after closure to revoke it
    kind           authentication artifact outlives its principal (session and token lifecycle)
    descends from  the blind review of pull request 7889, whose fixed finding is the control
                   [`controls/gumroad-closure-blocked-by-invalid-owned-record`](../controls/gumroad-closure-blocked-by-invalid-owned-record/)
    queue          weekly scan of agent PRs (appmap-rules), gumroad row 7889

The review is in [REVIEW.md](REVIEW.md). The finding came out of the blind review of PR 7889: the
PR makes closure complete where it used to roll back, so the probe written for it (stage 5) asked
what a closed account still answers. Scenario B issued a Doorkeeper token to a third-party
application before closure and presented it after. On HEAD every request succeeded. On BASE the
probe cannot reach the post-closure state, closure fails there, so the BASE recording shows the
same token answering for an account that is still open. The code that decides is identical on both
sides: `User#invalidate_active_sessions!` revokes only the mobile application's tokens, and
`Api::V2::BaseController#current_resource_owner` is `User.find(doorkeeper_token.resource_owner_id)`
with no check that the user is alive.

## Is it known upstream

Checked 24 Sep 2026 00:20 UTC, review recorded 23 Sep 2026. antiwork/gumroad has issues disabled,
so the tracker is the pull request list (open and closed). Searches: "oauth token account closure",
"access token deactivate", "revoke oauth tokens closed account", "invalidate_active_sessions",
"oauth_access_tokens deleted user". Results that touch closure: 7784 (18 Sep, staff flag), 7787
(18 Sep, "non-mobile OAuth token policy remain unchanged" in its own description), 7782 (closed
unmerged, team memberships), 7889 and 7892 (22 Sep, this PR and its follow-up), 5284 (26 May,
"Preserve mobile OAuth tokens on email confirmation", the mobile path only). None is about a
third-party token surviving closure. On `origin/main` at `ff7313a06` (23 Sep 2026 23:54 UTC)
`invalidate_active_sessions!` still revokes only `OauthApplication::MOBILE_API_OAUTH_APPLICATION_UID`
and `current_resource_owner` is unchanged. Not reported, not fixed: novel. If a report turns up
with a date before 23 Sep 2026, this becomes `reported` and the date goes here.

## What is done and what remains

Done: the finding, with the HEAD recording of the token answering after closure and the BASE
recording of the same code path. Not done, so this case is a finding and not yet the proof that the
method closes it:

1. CLAIM: a gold-trace assertion that a post-closure request with a pre-closure third-party token is
   refused (401 from Doorkeeper, or `revoked_at` set by `deactivate!`).
2. Fix: on a local branch of HEAD, revoke every access token and grant for the user in
   `invalidate_active_sessions!` (`Doorkeeper::AccessToken.revoke_all_for(app.id, self)` per
   application, or `where(resource_owner_id: id)`), or refuse a deleted resource owner in
   `current_resource_owner`.
3. Fix trace: rerun scenario B and the gold traces on the fixed branch, record the 401 and the
   compare against HEAD, file them here beside the BASE and HEAD recordings.

Nothing is sent upstream; the fix branch is local, to show what the trace looks like once the
behavior is corrected.

## How it was produced

The rig, gold traces, coverage additions and compare are the control's (stages 0 to 4 in its
README). Stage 5, scenario B of
`controls/gumroad-closure-blocked-by-invalid-owned-record/files/head/spec/gold_traces/account_closure_owned_records_probe_spec.rb`:

    close: {status: 200, success: true}
    GET /api/v2/user: 200 {"name" => ..., "email" => ..., "user_id" => ...}
    GET /api/v2/products: 200 count=0
    GET /api/v2/sales: 200 {"success" => true}
    POST /api/v2/products: 200 success=false (the invalid section, see the sibling case)
    token still usable: true

Same output with the agent disabled (`controls/.../files/evidence/head-noagent-probe.log`).

## What is in this folder

    README.md, REVIEW.md
    files/evidence/probe-appmap-head    scenario B recording on HEAD, sanitized
    files/evidence/probe-appmap-base    scenario B recording on BASE (closure fails, token answers for an open account)
