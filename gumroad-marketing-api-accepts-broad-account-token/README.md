# Gumroad: the marketing API lets a broad `account` token post to the seller's X account

<!-- cover:start -->
## At a glance

An OAuth app holding only Gumroad's broad legacy `account` scope could read a product's marketing recommendations, approve the drafted copy and post it to the seller's X account. PR 7749 requires the specific marketing scope. **Access control (OAuth scopes), web requests, outbound posting.** Control: found blind on BASE; HEAD is the fix.

![What goes wrong](diagrams/issue-flow.svg)

## What the recordings show

Every call, query and exception below is from the AppMap recordings committed in this folder. The boxes quote the source line behind each step. Drawn with the `appmap-diagram` skill from getappmap/skills; the notes behind them are in [`diagrams/`](diagrams/), so they can be drawn again.

**Before the fix** (BASE `2907bb9f4`): the account-only token passes `doorkeeper_authorize!`; the copy is approved and the tweet is posted.

![sequence-base](diagrams/sequence-base.png)

**After the fix** (HEAD `465a43051`, PR 7749): `doorkeeper_authorize!` requires the marketing scope; both requests are refused with 403.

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
    what it is     Creator commerce platform: products, purchases, payouts, and a marketing API that
                   drafts and posts social-media copy for a seller's products
    stack          Ruby 3.4, Rails, Doorkeeper OAuth, MySQL 8, Redis, Elasticsearch, MinIO (all in Docker),
                   rspec with FactoryBot
    BASE           2907bb9f4   main before the change (committed 2026-09-17 13:22:01 EDT)
    HEAD           465a43051   main after the change, the squash merge of pull request 7749 (2026-09-17 13:22:11 EDT)
    bug documented pull request 7749 "Require the narrow OAuth scope for marketing actions", an agent-authored PR
    bug fixed      17 Sep 2026, pull request 7749: one `before_action { require_oauth_scope! :edit_emails }`
                   on `Api::V2::MarketingActionsController`, plus the API document and a controller spec
    kind           authorization boundary: a token that never asked for the marketing scope reads, approves
                   and executes a public post, because the v2 base controller adds `account` to every
                   scope check and the new controller did not opt out as its sibling new controllers do
    queue          weekly scan of agent PRs (appmap-rules), gumroad row 7749, known-bug track

The review of HEAD against BASE is in [REVIEW.md](REVIEW.md), written as the review the pull
request would have received before merge. This README records how it was produced, one section
per stage of the [protocol](../PROTOCOL.md). The behavior is present on BASE and gone on HEAD. It
is the fourth Gumroad case and reuses the rig from the first (7861): the same manifest and two gold
traces, cherry-picked onto both commits, with one addition to `appmap.yml` described at stage 5.

One thing to say up front. BASE's own API document (`docs/marketing-api.md`) said the marketing
endpoints accept "the legacy `account` fallback", so on BASE the behavior was written down. It is
filed as a defect because the project's rule for new v2 endpoints is the opposite: every other
controller added with a narrow scope (`media`, `pages`, `direct_uploads`, `sales` revoke, `users`
profile layout) calls `require_oauth_scope!` to refuse `account`, and the marketing controller,
whose action is an irreversible public post on the seller's behalf, did not. The PR says the same
by changing the sentence in the document to "The broad legacy `account` scope is not accepted."

## What the application does

Gumroad's public API v2 is authorized with Doorkeeper OAuth tokens. `Api::V2::BaseController`
overrides `doorkeeper_authorize!(*scopes)` as `super(*scopes, :account)`, so a controller that asks
for `edit_emails` also admits any token carrying the broad legacy `account` scope. Newer endpoints
with a narrower boundary add `require_oauth_scope!(*scopes)`, which answers 403 unless the token
itself holds one of the named scopes. The marketing API (`/api/v2/products/:id/marketing/recommendations`,
`/api/v2/marketing_actions/:id/{approve,execute,cancel}`) drafts a `Marketing::Action` per channel,
lets the client approve the copy with a confirmation token, and on execute calls
`Marketing::XApi.post_tweet` with the seller's stored X credentials, then marks the action `posted`
with the tweet id. The seller must have `auto_marketing` enabled and be outside the holdout.

## Stage 0: prerequisites, before AppMap

Held from the earlier Gumroad cases on the same machine: `bundle install`, `npm install`, Vite
test build, `RAILS_ENV=test bin/rails db:prepare` and `db:seed` against MySQL in Docker. The
project's own request specs green against the real database. `bin/rails s` answering `GET /` 200.
AppMap CLI 3.203.0 and the `appmap` gem 1.1.1. One environment fault met in this case, not a
finding: the test database had lost its seed rows (the shared Stripe `MerchantAccount`) between
cases, and the license-key gold trace failed with `Validation failed: We couldn't charge your card`
until `RAILS_ENV=test bin/rails db:seed` was rerun. `reproduce.sh` seeds for that reason.

## Stage 1: where the change is

One production line: `before_action { require_oauth_scope! :edit_emails }` added after the
existing `before_action { doorkeeper_authorize! :edit_emails }`. The conditions that matter: a
token whose only scope is `account`, a seller eligible for auto-marketing with X credentials, and
the three requests that take an action from recommended to posted. The controls are a token with
`edit_emails` (must keep working), one with an unrelated scope (`edit_products`, must be refused
on both sides) and no token (401 on both sides). That chose the probe's three examples.

## Stage 2: the baseline on BASE

`appmap.yml`, `gold_traces/manifest.yaml` and the two gold traces (license-key lookup request,
frozen-time refund) are the 7861 rig, cherry-picked. `check --record` on BASE: `Checked 2
trace(s): suitable and stable across two recordings.` `update` seeded both.

## Stage 3: apply the change

A worktree at HEAD with the same commits cherry-picked. `check --record`: `Checked 2 trace(s):
suitable and stable across two recordings.` `update` seeded both.

## Stage 4: review the drift and the coverage

`review.mjs compare` between the two baseline commits: `Traces: 0 changed, 0 new, 0 removed.
SQL: 0 new queries, 0 removed. API: no breaking change.` `covers --name` for
`MarketingActionsController`, `doorkeeper_authorize!` and `Marketing::XApi`: `No baseline runs a
code object matching` each (`files/evidence/gold-traces-covers.log`). Nothing ordinary reaches
the changed code, so the probe is the gold trace for it. The project's own test for the change is
a controller spec (`spec/controllers/api/v2/marketing_actions_controller_spec.rb`), which does not
run the route or the X API path.

## Stage 5: go deep on that area, on both branches

`files/base/spec/gold_traces/marketing_scope_probe_spec.rb` (identical on HEAD), a request spec
with three examples, all against the real routes with real Doorkeeper tokens
(`create("doorkeeper/access_token", scopes: ...)`): (1) an `account`-only token reads the
recommendations. (2) the same token approves and executes a recommended action, then the action
row's status and the number of requests made to `Marketing::XApi::TWEETS_URL` are read.
(3) controls: `edit_emails` approves and executes, `edit_products` reads recommendations, no token
reads recommendations. Each example logs status and state before asserting. The one stub is
WebMock on `https://api.twitter.com/2/tweets`, answering 201 with a tweet id, so that the path up
to and including `Marketing::XApi.post_tweet` runs without a real X account.

One addition to `appmap.yml` for this case: the scope checks are private methods on the base
controller and the Ruby agent hooks public and protected methods only, so a `functions:` entry
records `Doorkeeper::Rails::Helpers#doorkeeper_authorize!` from the gem with the
`security.authorization` label. `require_oauth_scope!` itself stays invisible to the recording;
where it fires, the trace shows `doorkeeper_authorize!` returning and then the 403 with no
controller action called.

BASE: `3 examples, 2 failures`, `account` token `{status: 200, channels: ["x", "instagram",
"youtube", "tiktok"]}` and `{approve: 200, execute: 200, action: "posted", tweets: 1}`.
HEAD: `3 examples, 0 failures`, `{status: 403}` and `{approve: 403, execute: 403, action:
"recommended", tweets: 0}`. Controls identical on both sides: `edit_emails` posts, `edit_products`
403, no token 401.

## Stage 6: compare and review

The recordings (`files/evidence/{base,head}-tree.txt`) share `doorkeeper_authorize!` on every
request. On BASE it is followed by `MarketingActionsController#approve` and `#execute`, two
`UPDATE marketing_actions` for the status transitions, `Marketing::XApi.post_tweet` and a third
UPDATE writing the tweet id, then 200. On HEAD the `account` token's requests end at 403 straight
after `doorkeeper_authorize!`, with no controller action, no UPDATE and no `post_tweet`. The
`edit_emails` control tree is the same on both sides.

The review is [REVIEW.md](REVIEW.md). One finding, latent on BASE and fixed by the change,
medium. Intended behavior confirmed. No unintended change. Two observations noted and not filed.

**Which stage made the bug visible.** Stage 1 read the base controller's `super(*scopes, :account)`
and the list of sibling controllers that opt out of it, stage 4 said no ordinary trace reaches the
marketing controller, stage 5 minted a token with only the broad scope and drove the action to a
post. The PR's title says "require the narrow scope". The recording says what the broad one could
do before: post on the seller's X account.

**Not an artifact of tracing.** The same probe with the agent disabled (`APPMAP=false`) on BASE:
`3 examples, 2 failures`, the same logged state, no recording written
(`files/evidence/base-noagent-probe.log`).

## What the environment could not show

The X API is stubbed at the HTTP boundary, so what X would have done with the request is not
observed, only that the application sent it and recorded the tweet id. Instagram, YouTube and
TikTok channels are recommended but only the X channel is executed. Whether any third-party
client in the wild holds an `account`-only token is outside the recording.

## Tool limitations met

- Private methods are not hooked by the Ruby agent, from `packages:` or from `functions:`. The
  `Api::V2::BaseController` overrides cannot appear in a recording without a change to the
  project; the gem's public `doorkeeper_authorize!` is recorded instead.
- The test database's seed rows are not restored by `db:prepare` on an existing database. A gold
  trace that needs them fails as if the app were broken until `db:seed` is run.
- The sanitized recordings still carried `set-cookie` response headers and the test tokens in the
  request parameters. The copies here have the header removed and the token values redacted.

## What is in this folder

    REVIEW.md                       the AppMap behavioral review, findings first
    reproduce.sh                    lays files/base and files/head onto the two commits, runs the probe on
                                    each, prints the logged state and trees, compares gold traces
                                    (RECORD=1 re-records the baselines, AGENT=0 is the agent-disabled control)
    files/base, files/head          everything added on top of each commit: appmap.yml, the Gemfile, .gitignore,
                                    .gitattributes and CLAUDE.md lines (setup-lines.patch) and the Gemfile.lock
                                    patch, gold_traces (manifest, two baseline recordings), the refund gold spec
                                    and the probe, plus gold_traces/evidence/probe with the three sanitized probe
                                    recordings and gold_traces/evidence/probe.log
    files/evidence/                 request trees of both sides (tree.py), the agent-disabled BASE run, the covers
                                    output, the gold-trace change report
    files/tree.py                   prints the requests, scope checks, marketing controller and service calls,
                                    marketing_actions writes and exceptions of a recording

Nothing here is sent to the upstream project. The setup and the probe are added on top of two of
its existing commits in a local clone.

## Reproduce the review

Needs Linux x86_64 with Docker, git, Ruby 3.4.3 with bundler, Node 22, Python 3, the AppMap CLI
and skills under `~/.appmap`, about 6 GB free, and network to github.com, rubygems.org, the npm
registry and Docker Hub. About 20 minutes with `RECORD=1`.

    git clone https://github.com/evlawler/goldtrace-examples
    cd goldtrace-examples/gumroad-marketing-api-accepts-broad-account-token
    RECORD=1 ./reproduce.sh

Expected: BASE `3 examples, 2 failures`, the `account` token posting (`action: "posted", tweets: 1`).
HEAD `3 examples, 0 failures`, the same token 403 everywhere and the action still `recommended`.
Gold traces `0 changed`, and `covers` finding no baseline for the three names. Then
`AGENT=0 ./reproduce.sh` for the same BASE result with the agent disabled.

Repositories, commits and pull request numbers are named. The people who wrote them are not.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
