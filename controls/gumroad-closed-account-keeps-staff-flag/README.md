# Gumroad: a closed account, and the Gumroad account's team members, keep the staff flag

<!-- cover:start -->
## At a glance

Closing an account left its staff flag set, and closing the Gumroad company account left the flag set on all its team members: they could still open the admin area and impersonate users. PR 7784 clears the flags on closure. **Access control (staff privileges), web requests, SQL.** Control: found blind on BASE; HEAD is the fix. The admin API token it missed is a separate novel case.

![What goes wrong](diagrams/issue-flow.svg)

## What the recordings show

Every call, query and exception below is from the AppMap recordings committed in this folder. The boxes quote the source line behind each step. Drawn with the `appmap-diagram` skill from getappmap/skills; the notes behind them are in [`diagrams/`](diagrams/), so they can be drawn again.

**Before the fix** (BASE `efc357177`): after closure, the team member's impersonation request still runs the admin action.

![sequence-base](diagrams/sequence-base.png)

**After the fix** (HEAD `c8daccf9d`, PR 7784): `clear_team_member_flags!` runs inside closure, and the later impersonation request no longer reaches the admin action.

![sequence-head](diagrams/sequence-head.png)

## Reproduce it

```sh
./reproduce.sh            # rebuild both commits and compare the committed recordings
RECORD=1 ./reproduce.sh   # also re-run the tests and re-record
```

Full requirements and steps: [Reproduce the review](#reproduce-the-review).

---
<!-- cover:end -->

track          control, known defect, HEAD is the fix, found blind on BASE. The second finding the same
                   probe made, latent on both sides, is its own novel case:
                   [`gumroad-admin-api-token-outlives-closed-account`](../../gumroad-admin-api-token-outlives-closed-account/)
    upstream       antiwork/gumroad
    what it is     Creator commerce platform: products, purchases, payouts, a staff admin area behind
                   a single `is_team_member` flag on the user row, and an internal admin API
    stack          Ruby 3.4, Rails, MySQL 8, Redis, Elasticsearch, MinIO (all in Docker), rspec with FactoryBot
    BASE           efc357177   main before the change (committed 2026-09-18 12:51:51 EDT)
    HEAD           c8daccf9d   main after the change, the squash merge of pull request 7784 (2026-09-18 13:45:01 EDT)
    bug documented pull request 7784 "Clear the team-member staff flag when an account is closed",
                   a PR whose description names the surfaces that read the flag
    bug fixed      18 Sep 2026, pull request 7784: `User#clear_team_member_flags!`, called from
                   `User#deactivate!` and from the GDPR erasure transaction
    kind           authorization: closure never cleared the one flag every staff surface reads,
                   so a closed account (and the Gumroad account's members) stayed staff
    queue          weekly scan of agent PRs (appmap-rules), gumroad row 7784, known-bug track

The review of HEAD against BASE is in [REVIEW.md](REVIEW.md), written as the review the pull
request would have received before merge. This README records how it was produced, one section
per stage of the [protocol](../../PROTOCOL.md). The flag behavior is present on BASE and gone on
HEAD; a second, narrower behavior (an internal admin API token outliving its holder's account)
is present on both. It is the sixth Gumroad case and reuses the rig from the first (7861): the
same `appmap.yml`, manifest and two gold traces, cherry-picked onto both commits.

## What the application does

`POST /users/deactivate` (Settings > Advanced > Delete your Gumroad account) runs
`UserPolicy#deactivate?` and then `User#deactivate!` on the current seller: sets `deleted_at`,
clears the username, deletes the products, cancels subscriptions, invalidates web sessions and
revokes the mobile application's OAuth tokens, all in one transaction. Staff status is the
`is_team_member` bit in `users.flags`; `Admin::BaseController#require_admin!`,
`Impersonate#can_impersonate?` and the other staff surfaces read it and nothing else. Members of
the Gumroad account (`hi@gumroad.com`) get the flag when their membership is created and lose it
when the membership is removed. `GdprDataErasureService` (console only) closes the account if it is
still open and anonymizes the row. The internal admin API (`/internal/admin/*` on the API host) is
authorized by a bearer `AdminApiToken` minted through a PKCE exchange for a signed-in staff user.

## Stage 0: prerequisites, before AppMap

Held from the earlier Gumroad cases on the same machine, then rerun on the two new worktrees:
`bundle install`, `npm install`, the Vite test build, `RAILS_ENV=test bin/rails db:prepare` and
`db:seed` against MySQL in Docker, the project's own request specs green against the real
database, `bin/rails s` answering `GET /` 200. AppMap CLI 3.203.0 and the `appmap` gem 1.1.1.

One protocol deviation, recorded rather than hidden: the AppMap commits from case 7861
(`appmap.yml`, Gemfile line, manifest) were cherry-picked onto both worktrees before the gate was
rerun on them. The gate passed afterwards. Two environment faults on the way, neither a finding:
the seeded Stripe merchant account was missing again (`Validation failed: We couldn't charge your
card` from the purchase factory) until `db:seed` was rerun, and `bin/vite build --mode=test` wrote
to `public/vite-dev` so the specs could not find `entrypoints/email.ts` until `public/vite-test`
was symlinked to it. `reproduce.sh` does the seed and the build.

## Stage 1: where the change is

Twenty production lines in `app/models/user.rb` and `app/services/gdpr_data_erasure_service.rb`.
The conditions that matter: an account with the flag closes (its own row), the Gumroad account
closes (its members' rows through `seller_memberships`), an account closed before the change is
erased (`deactivate_account!` returns early, the flag call must still run before the email is
anonymized). The controls: a staff user with no relation to the closing account, and a token or
session the closure is meant to survive or not. The PR's own description says why: closure revokes
only the mobile application's tokens, so an already-issued token kept resolving a closed staff
account. That chose the probe's three scenarios and its token control.

## Stage 2: the baseline on BASE

`appmap.yml`, `gold_traces/manifest.yaml` and the two gold traces (license-key lookup request,
frozen-time refund) are the 7861 rig, cherry-picked. `update --record` on BASE:
`Blessed 0, seeded 2, unchanged 0 (of 2).`

## Stage 3: apply the change

A worktree at HEAD with the same commits cherry-picked. `check --record` reported the license-key
trace `Nondeterministic` on one pass; `update --record` then recorded it stable and seeded both:
`Blessed 0, seeded 2, unchanged 0 (of 2).`

## Stage 4: review the drift and the coverage

`review.mjs compare` between the two baseline commits: `Traces: 0 changed, 0 new, 0 removed.
SQL: 0 new queries, 0 removed. API: no breaking change.` (`files/evidence/gold-traces-compare.txt`).
`covers --name` for `User#deactivate!`, `clear_team_member_flags`, `GdprDataErasureService`,
`require_admin`, `AdminApiToken.authenticate` and `can_impersonate`: `No baseline runs a code
object matching` each. Nothing ordinary reaches the changed code or the gates it feeds, so the
probe is the gold trace for it. The project's own tests for the change are model and service specs
that call the methods directly, not the routes.

## Stage 5: go deep on that area, on both branches

`files/base/spec/gold_traces/closed_staff_account_probe_spec.rb` (identical on HEAD), a request
spec with three examples, no stubs. (A) The Gumroad account, a member of it with the flag, and an
unrelated staff user. The member's `GET /admin/impersonate` is tried before and after the Gumroad
account closes itself through `POST /users/deactivate` (signed in as its owner, on the web host),
and the unrelated user's after. Each try logs the status, the redirect target and whether the
impersonation key was written to Redis. (B) A staff member obtains an admin API token through the
real PKCE exchange on the API host, uses it on `whoami` and `users/info?email=` (a buyer's email
comes back), closes their account, uses the token again, then revokes it and tries once more.
(C) A staff member closes their account, then `GdprDataErasureService#perform!` is called on the
closed row (the service has no route). Every scenario logs the reloaded rows' `deleted?` and
`is_team_member?` before asserting.

BASE: `3 examples, 3 failures`. The Gumroad row and the member's row keep `team_member=true`
after the closure and the member is still admitted (302 `/products`, Redis written). The staffer's
row keeps the flag; the token answers 200 with the buyer's email after closure. The erased row
keeps the flag.
HEAD: `3 examples, 1 failure`. Both rows go `team_member=false`, the member is refused (302 `/`,
no Redis write), the unrelated user is still admitted. The staffer's flag is cleared and the
erased row's flag is cleared. The one failure is the token: still 200 with the buyer's email after
closure, 401 only after the explicit revoke.

## Stage 6: compare and review

The recordings (`files/evidence/probe-{base,head}-closure-tree.txt`) share `UsersController#deactivate`,
`UserPolicy#deactivate?`, `User#deactivate!`, the `deleted_at` UPDATE and
`User#invalidate_active_sessions!` on every closure. HEAD adds `User#clear_team_member_flags!` under
`deactivate!` with one `UPDATE users SET flags` per affected row (two in scenario A, one in B and
C), and in scenario C a second call from the erasure service with no UPDATE, the row already
cleared. On BASE the member's post-closure `GET /admin/impersonate` reaches
`Admin::BaseController#impersonate` and `Impersonate#impersonate_user`; on HEAD it reaches neither.
The token path, `AdminApiToken.authenticate` → `AdminApiToken#active?` → `true` → 200, is the same
on both sides until the revoke.

The review is [REVIEW.md](REVIEW.md). Two findings: the flag, latent on BASE and fixed by the
change, medium; the surviving admin API token, latent on BASE and unchanged by the change, low.
Intended behavior confirmed. No unintended change.

**Which stage made the bug visible.** Stage 1 read the PR's own statement that only the mobile
tokens are revoked, stage 4 said no ordinary trace reaches the closure or the staff gate, stage 5
closed the Gumroad account through the real route and watched the member's staff request go through
on BASE and be refused on HEAD, and watched the admin API token go through on both.

**Not an artifact of tracing.** The same probe with the agent disabled (`APPMAP=false`) on both
sides: the same logged lines, `3 failures` on BASE and `1 failure` on HEAD, no recording written
(`files/evidence/{base,head}-noagent-probe.log`).

## What the environment could not show

Other OAuth applications' tokens on the Doorkeeper path (`current_api_user` → `can_impersonate?`),
the path the PR's description has in mind, were not exercised; `can_impersonate?` reads the flag
HEAD clears. Suspension and reactivation were not exercised. `GdprDataErasureService` was called
directly because it has no route.

## Tool limitations met

- `appmap sanitize` left nested `rack.request.cookie_hash` values and array-valued `set-cookie`
  headers in place. `files/redact_cookies.py` redacts them; the copies here have been through it and
  contain no session cookie, `Bearer ` value or profiler cookie.
- `require_admin!`, a private before_action, is not in the recordings under this `appmap.yml`; its
  effect (no controller action event, 302 to `/`) is.
- `check --record` called the license-key gold trace nondeterministic on one HEAD pass and stable
  on the next.

## What is in this folder

    REVIEW.md                       the AppMap behavioral review, findings first
    reproduce.sh                    lays files/base and files/head onto the two commits, runs the probe on
                                    each, prints the logged state and closure trees, compares gold traces
                                    (RECORD=1 re-records the baselines, AGENT=0 is the agent-disabled control)
    files/base, files/head          everything added on top of each commit: appmap.yml, the Gemfile, .gitignore,
                                    .gitattributes and CLAUDE.md lines (setup-lines.patch) and the Gemfile.lock
                                    patch, gold_traces (manifest, two baseline recordings), the refund gold spec
                                    and the probe
    files/evidence/                 the three sanitized probe recordings per side (probe-appmap-{base,head}),
                                    the probe logs with and without the agent, the closure trees (tree.py),
                                    the compare output and the gold-trace change report
    files/tree.py                   prints the requests, closure and token calls, and user/token writes of a recording
    files/redact_cookies.py         second redaction pass over sanitized recordings

Nothing here is sent to the upstream project. The setup and the probe are added on top of two of
its existing commits in a local clone.

## Reproduce the review

Needs Linux x86_64 with Docker, git, Ruby 3.4.3 with bundler, Node 22, Python 3, the AppMap CLI
and skills under `~/.appmap`, about 6 GB free, and network to github.com, rubygems.org, the npm
registry and Docker Hub. About 20 minutes with `RECORD=1`.

    git clone https://github.com/evlawler/goldtrace-examples
    cd goldtrace-examples/gumroad-closed-account-keeps-staff-flag
    RECORD=1 ./reproduce.sh

Expected: BASE `3 examples, 3 failures`, every row `team_member=true` after closure, the member
admitted, the token 200. HEAD `3 examples, 1 failure`, rows `team_member=false`, the member
refused, the token still 200 until revoked. Gold traces `0 changed`, `covers` finding no baseline
for the six names. Then `AGENT=0 ./reproduce.sh` for the same results with the agent disabled.

Repositories, commits and pull request numbers are named. The people who wrote them are not.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
