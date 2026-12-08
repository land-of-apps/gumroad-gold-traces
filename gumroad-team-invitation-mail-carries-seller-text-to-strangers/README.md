# Gumroad: a team invitation mails the seller's own display name, as subject and body, to any address the seller types in

<!-- cover:start -->
## At a glance

Any account, even one never reviewed and with no products, could type a stranger's address into the team-invitation form and Gumroad would email them from noreply@gumroad.com with the seller's own display name as the subject and body. With the name set to a fake charge notice and a phone number, that is a phishing mail sent by Gumroad. PR 7760 fixed it. **Outbound email, content injection, rate limits.** Control: found blind on BASE; HEAD is the fix.

![What goes wrong](diagrams/issue-flow.svg)

## What the recordings show

Every call, query and exception below is from the AppMap recordings committed in this folder. The boxes quote the source line behind each step. Drawn with the `appmap-diagram` skill from getappmap/skills; the notes behind them are in [`diagrams/`](diagrams/), so they can be drawn again.

**Before the fix** (BASE `c9cc62fbf`): the invitation is sent with the seller-written name as subject.

![sequence-base](diagrams/sequence-base.png)

**After the fix** (HEAD `047adeb83`, PR 7760): the throttle now checks whether the sender is trusted and caps unreviewed sellers, and the mail no longer carries the display name.

![sequence-head](diagrams/sequence-head.png)

## Reproduce it

```sh
./reproduce.sh            # rebuild both commits and compare the committed recordings
RECORD=1 ./reproduce.sh   # also re-run the tests and re-record
```

Full requirements and steps: [Reproduce the review](#reproduce-the-review).

---
<!-- cover:end -->

track          control, known defect, HEAD is the fix; the review found it blind on BASE
    upstream       antiwork/gumroad
    what it is     Creator commerce platform: products, purchases, payouts, team accounts with roles
    stack          Ruby 3.4, Rails, MySQL 8, Redis, Elasticsearch, MinIO (all in Docker), rspec with
                   FactoryBot, Action Mailer test deliveries
    BASE           c9cc62fbf   main before the change (committed 2026-09-17 17:22 EDT)
    HEAD           047adeb83   main after the change, the squash merge of pull request 7760 (2026-09-17 17:56 EDT)
    bug documented pull request 7760 "Stop team invitations from carrying seller-written text to strangers",
                   an agent-authored PR written after the mail provider flagged 504k such messages
    bug fixed      17 Sep 2026, pull request 7760: fixed subject, display name only for reviewed active
                   sellers, three invitations in total for unreviewed sellers (revoked ones counted)
    kind           platform sending reputation lent to free text from an unreviewed account. The
                   per-window rate cap that already existed bounds the rate, not the content
    queue          weekly scan of agent PRs (appmap-rules), gumroad row 7760, known-bug track

The review of HEAD against BASE is in [REVIEW.md](REVIEW.md), written as the review the pull
request would have received before merge. This README records how it was produced, one section
per stage of the [protocol](../PROTOCOL.md). The defect is present on BASE and gone on HEAD. It is
the second Gumroad case and reuses the rig from the first (7861): the same `appmap.yml`,
manifest and two gold traces, cherry-picked onto both commits.

## What the application does

A seller invites people to their team from the settings page: `POST /settings/team/invitations`
with an email and a role. `Settings::Team::InvitationsController#create` authorizes with
`TeamInvitationPolicy`, validates the `TeamInvitation`, reserves a send in `TeamInvitationThrottle.check`
(a Redis Lua script, 10 an hour and 50 a day per seller, added by an earlier PR), saves the row
and enqueues `TeamMailer#invite`, which mails the address from `noreply@gumroad.com`. Invitations
can be revoked (`update_as_deleted!`) and resent (`PUT .../resend_invitation`). A seller's display
name is free text (the only validation forbids colons), and every new account starts in
`user_risk_state: not_reviewed`.

## Stage 0: prerequisites, before AppMap

Held from the 7861 case on the same machine: `bundle install`, `npm install`, Vite build,
`RAILS_ENV=test bin/rails db:prepare` against MySQL in Docker. The project's own request specs
green against the real database. `bin/rails s` answering `GET /` 200. The recorded request specs
free of `webmock`, `stub_request` and `allow(`. AppMap CLI 3.203.0 and the `appmap` gem 1.1.1.
One environment fault met in this case, not a finding: the shared test database had lost its
seeded Stripe merchant account (a schema reload from another worktree), which failed the
license-lookup gold trace with "We couldn't charge your card" until `db:seed` was rerun.
`reproduce.sh` seeds after `db:prepare` for that reason.

## Stage 1: where the change is

Four production files. The controller gains `before_action :refuse_inactive_sender` on `create`
and `resend_invitation`, and in `create` a check `TeamInvitationThrottle.unreviewed_limit_reached?`
ahead of the per-window throttle. The service gains `trusted_sender?` (`compliant? &&
account_active?`) and `unreviewed_limit_reached?` (`team_invitations.count >= 3`, all rows, revoked
included). The mailer's subject becomes `"You've been invited to join <username> on Gumroad"` and
`@seller_name` is the display name only for a trusted sender, else the email, and the view prints the
email once. The conditions that matter: an unreviewed seller with a chosen display name, more than
three invitations with one revoked, and a suspended seller resending. That chose BASE and HEAD and
the probe's three scenarios, and was used again only at stage 6 to judge the result.

## Stage 2: the baseline on BASE

`appmap.yml`, `gold_traces/manifest.yaml` and the two gold traces (license-key lookup request,
frozen-time refund) are the 7861 rig, cherry-picked. `check --record` on BASE: `Checked 2
trace(s): suitable and stable across two recordings.` `update` seeded both.

## Stage 3: apply the change

A worktree at HEAD with the same commits cherry-picked. `check --record`: `Checked 2 trace(s):
suitable and stable across two recordings.` `update` seeded both.

## Stage 4: review the drift and the coverage

`review.mjs compare` between the two baseline commits: `Traces: 0 changed, 0 new, 0 removed.
SQL: 0 new queries, 0 removed. API: no breaking change.` `covers --name TeamInvitation`,
`--name TeamMailer`, `--name InvitationsController`: `No baseline runs a code object matching`
each. Nothing ordinary reaches the changed code, so the probe is the gold trace for it.

## Stage 5: go deep on that area, on both branches

`files/base/spec/gold_traces/team_invitation_probe_spec.rb` (identical on HEAD), a request spec
with three examples: (1) an unreviewed seller with the display name `"GeekSquad charge of $499.99
posted, call 1-800-555-0100 to cancel"` invites a stranger, the mail job is performed, the
delivered mail's subject and body are read. (2) the same seller sends three invitations, revokes
one, sends a fourth. (3) the seller is suspended and resends an existing invitation. Each example
logs the response, the row counts and the deliveries before asserting the intended outcome. Getting
the requests to reach the controller took four corrections, none to the project: the seller name
had to lose its colon (validation), the host had to be one of `VALID_REQUEST_HOSTS` (the domain
constraint 404s otherwise), Devise's mappings had to be loaded before `sign_in`, and the sign-in
had to be repeated before each request because the test host does not return the session cookie.
Rails' CSRF check is switched off around the examples.

BASE: `3 examples, 2 failures`, subject carries the name, `invitations 4, alive 3, deliveries 4`.
HEAD: `3 examples, 0 failures`, subject `"You've been invited to join geeksq on Gumroad"`,
`invitations 3, alive 2, deliveries 3`. The suspended resend is refused on both.

## Stage 6: compare and review

The recordings (`files/evidence/{base,head}-tree.txt`) share the route, policy, throttle and INSERT
for the first three invitations and differ where the diff says: HEAD adds `User#account_active?`
before the action and `unreviewed_limit_reached? → trusted_sender?` inside it, and the mailer calls
`trusted_sender?` where BASE calls `User#display_name`. On the fourth invitation HEAD returns
after `trusted_sender?` with no `TeamInvitationThrottle.check`, no INSERT and no mail.

The review is [REVIEW.md](REVIEW.md). One finding, latent on BASE and fixed by the change, medium.
Intended behavior confirmed. No unintended change. Three observations noted and not filed. The
one worth reading is that the PR's `refuse_inactive_sender` is shadowed for suspended sellers by
`ApplicationController#check_suspended`, which is what actually answered the resend on both sides
(the recording has no controller frame and no `account_active?` call for it), so the probe's third
scenario is a control, not a difference.

**Which stage made the bug visible.** Stage 4 said nothing reaches the changed code, stage 1 said
what the conditions are, stage 5 built them. Reading the delivered mail and the row count before
asserting is what turned "the PR changes a subject line" into "a fourth stranger is mailed after a
revocation".

**Not an artifact of tracing.** The same probe with the agent disabled (`APPMAP=false`) on BASE:
`3 examples, 2 failures`, the same logged state, no recording written
(`files/evidence/base-noagent-probe.log`). The `appmap` gem records in the test environment
whenever `APPMAP` is unset, so the variable has to be `false` for a control.

## What the environment could not show

Mail is Action Mailer's test delivery, so the provider's handling is outside the recording. One
seller shape only. The compliant-seller branch and the once-compliant-now-suspended fallback are
the PR's own mailer and service specs, not recorded. The settings page that renders the JSON is
not exercised.

## Tool limitations met

- A shared test database between worktrees loses its seeds when one worktree reloads the schema, and
  the gold trace that needs them then fails as if the app were broken. Seed after prepare.
- The Ruby agent records the request path sanitized (`<v78>`) in `path_info`, and `normalized_path_info`
  keeps the route, which is what `tree.py` prints.
- The sanitized recordings still carry `set-cookie` response headers with the test session. The
  copies here have that header removed.

## What is in this folder

    REVIEW.md                       the AppMap behavioral review, findings first
    reproduce.sh                    lays files/base and files/head onto the two commits, runs the probe on
                                    each, prints the logged state and trees, compares gold traces
                                    (RECORD=1 re-records the baselines, AGENT=0 is the agent-disabled control)
    files/base, files/head          everything added on top of each commit: appmap.yml, the Gemfile, .gitignore,
                                    .gitattributes and CLAUDE.md lines (setup-lines.patch) and the Gemfile.lock
                                    patch, gold_traces (manifest, two baseline recordings), the refund gold spec
                                    and the probe, plus gold_traces/evidence/probe with the three sanitized probe
                                    recordings and the probe log
    files/evidence/                 request trees of both sides (tree.py), the agent-disabled BASE run, the gold-trace
                                    change report
    files/tree.py                   prints the requests, invitation path, write statements and exceptions of a recording

Nothing here is sent to the upstream project. The setup and the probe are added on top of two of
its existing commits in a local clone.

## Reproduce the review

Needs Linux x86_64 with Docker, git, Ruby 3.4.3 with bundler, Node 22, Python 3, the AppMap CLI
and skills under `~/.appmap`, about 6 GB free, and network to github.com, rubygems.org, the npm
registry and Docker Hub. About 20 minutes with `RECORD=1`.

    git clone https://github.com/evlawler/goldtrace-examples
    cd goldtrace-examples/gumroad-team-invitation-mail-carries-seller-text-to-strangers
    RECORD=1 ./reproduce.sh

Expected: BASE `3 examples, 2 failures` with the seller's text in the subject and `invitations: 4,
deliveries: 4`. HEAD `3 examples, 0 failures`, subject `You've been invited to join geeksq on
Gumroad`, `invitations: 3, deliveries: 3`. Gold traces `0 changed`, and `covers` finding no baseline
for the three names. Then `AGENT=0 ./reproduce.sh` for the same BASE result with the agent disabled.

Repositories, commits and pull request numbers are named. The people who wrote them are not.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
