# Gumroad: the admin purchase search answers 500 for a creator filter combined with an amount or a date

<!-- cover:start -->
## At a glance

Gumroad's admin purchase search failed with a 500 whenever a creator filter was combined with an amount or a date: the query joins `links`, which also has `price_cents` and `created_at`, so the unqualified column names were ambiguous. PR 7880 qualified them. **SQL, web requests, resiliency.** Control: the review found it blind on BASE; HEAD is the fix.

![What goes wrong](diagrams/issue-flow.svg)

## What the recordings show

Every call, query and exception below is from the AppMap recordings committed in this folder. The boxes quote the source line behind each step. Drawn with the `appmap-diagram` skill from getappmap/skills; the notes behind them are in [`diagrams/`](diagrams/), so they can be drawn again.

**Before the fix** (BASE `f7da3e720`): the search query raises `StatementInvalid` on the ambiguous column.

![sequence-base](diagrams/sequence-base.png)

**After the fix** (HEAD `33d51bbde`, PR 7880): the columns are qualified as `purchases.price_cents`, and the purchase is returned.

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
    what it is     Creator commerce platform: products, purchases, payouts, and an internal admin API
                   that staff use to find purchases by creator, buyer, card, amount and date
    stack          Ruby 3.4, Rails, MySQL 8, Redis, Elasticsearch, MinIO (all in Docker), rspec with FactoryBot
    BASE           f7da3e720   main before the change (committed 2026-09-22 15:45:35 EDT)
    HEAD           33d51bbde   main after the change, the squash merge of pull request 7880 (2026-09-22 15:54:10 EDT)
    bug documented pull request 7880 "Qualify price_cents and created_at in the admin purchase search filters",
                   an agent-authored PR whose description cites the failing production request
    bug fixed      22 Sep 2026, pull request 7880: two raw SQL predicates in `AdminSearchService#search_purchases`
                   gain the `purchases.` qualifier, plus two service spec examples
    kind           data access: two filters join `links`, two filters name a bare column that `links` also has,
                   so MySQL refuses the statement whenever one of each is present
    queue          weekly scan of agent PRs (appmap-rules), gumroad row 7880, known-bug track

The review of HEAD against BASE is in [REVIEW.md](REVIEW.md), written as the review the pull
request would have received before merge. This README records how it was produced, one section
per stage of the [protocol](../PROTOCOL.md). The behavior is present on BASE and gone on HEAD. It
is the fifth Gumroad case and reuses the rig from the first (7861): the same `appmap.yml`,
manifest and two gold traces, cherry-picked onto both commits.

## What the application does

`GET /internal/admin/purchases/search` on the API host, authorized by a bearer `AdminApiToken`
minted for a staff user, maps its query parameters onto `AdminSearchService#search_purchases`
(`purchase_date` to `transaction_date`, `charge_amount` to `price`). The service starts from
`Purchase.order(created_at: :desc)` and adds one clause per present filter: `creator_email` finds
the seller and joins `links` on `links.user_id`, `transaction_date` adds
`created_at between ? and ?` over a two-day window, and `price` adds `price_cents between ? and ?` over
75% to 125% of the amount. The controller serializes each result, which includes a Stripe charge
lookup for the risk level, and answers `{count, purchases: [...]}`.

## Stage 0: prerequisites, before AppMap

Held from the earlier Gumroad cases on the same machine: `bundle install`, `npm install`, Vite
test build, `RAILS_ENV=test bin/rails db:prepare` and `db:seed` against MySQL in Docker. The
project's own request specs green against the real database. `bin/rails s` answering `GET /` 200.
AppMap CLI 3.203.0 and the `appmap` gem 1.1.1. Two environment faults met in this case, neither a
finding: the new worktrees had no `node_modules` and the Vite test build failed with `The vite
binary is not available` until Node was on PATH and `bin/vite build --mode=test` was run, and the
test database had again lost its seed rows, so the purchase factory failed with `Validation
failed: We couldn't charge your card` until `db:seed` was rerun. `reproduce.sh` does both.

## Stage 1: where the change is

Two production lines in `app/services/admin_search_service.rb`. The conditions that matter: a
filter that joins `links` (`creator_email` or `product_title_query`) together with a filter that
names a bare column (`transaction_date` or `price`). The controls are each of those filters
alone (must work on both sides) and a request with no token (401 on both sides). That chose the
probe's three examples: creator plus amount, creator plus date, and the controls.

## Stage 2: the baseline on BASE

`appmap.yml`, `gold_traces/manifest.yaml` and the two gold traces (license-key lookup request,
frozen-time refund) are the 7861 rig, cherry-picked. `check --record` on BASE: `Checked 2
trace(s): suitable and stable across two recordings.` `update` seeded both.

## Stage 3: apply the change

A worktree at HEAD with the same commits cherry-picked. `check --record`: `Checked 2 trace(s):
suitable and stable across two recordings.` `update` seeded both.

## Stage 4: review the drift and the coverage

`review.mjs compare` between the two baseline commits: `Traces: 0 changed, 0 new, 0 removed.
SQL: 0 new queries, 0 removed. API: no breaking change.` (`files/evidence/gold-traces-compare.txt`).
`covers --name` for `AdminSearchService`, `search_purchases` and `Admin::PurchasesController`:
`No baseline runs a code object matching` each (`files/evidence/gold-traces-covers.log`).
Nothing ordinary reaches the changed code, so the probe is the gold trace for it. The project's
own tests for the change are service specs that call `search_purchases` directly, not the route.

## Stage 5: go deep on that area, on both branches

`files/base/spec/gold_traces/admin_purchase_search_probe_spec.rb` (identical on HEAD), a request
spec with three examples against the real route on the API host (`host! API_DOMAIN`, the route is
behind a domain constraint) with a real `AdminApiToken.mint!` for a real admin user. The data is
a seller with one product at 98.69, one purchase of it dated 2026-09-21, and one unrelated
purchase. (1) `creator_email` with `charge_amount=98.69`. (2) `creator_email` with
`purchase_date=2026-09-21`. (3) controls: each of the three filters alone, and no token. Each
example logs the status, count and returned ids before asserting. The spec sets
`action_dispatch.show_exceptions` to `:all` for its duration so that an exception in the action
becomes the 500 the application would answer rather than being re-raised into the test. The one
stub is WebMock on `https://api.stripe.com/v1/charges/*`, the serializer's risk-level lookup, so
the path runs to a response without a Stripe account.

BASE: `3 examples, 2 failures`, `{status: 500, count: nil, ids: []}` for both combinations.
HEAD: `3 examples, 0 failures`, `{status: 200, count: 1, ids: [<the creator's purchase>]}` for
both. Controls identical on both sides: each filter alone 200 with count 1, no token 401.

## Stage 6: compare and review

The recordings (`files/evidence/{base,head}-tree.txt`) share `AdminApiToken.authenticate`,
`Api::Internal::Admin::PurchasesController#search` and `AdminSearchService#search_purchases` on
every request. On BASE the two combined requests issue one SELECT, `FROM purchases INNER JOIN
links ... AND (price_cents between ...)` (or `created_at`), and leave `search_purchases` with
`ActiveRecord::StatementInvalid: Mysql2::Error: Column 'price_cents' in where clause is
ambiguous`, and nothing follows. On HEAD the same SELECT reads `purchases.price_cents`
(`purchases.created_at`), is followed by the serializer's reload and
`Radar::ChargeRiskLevelService.fetch_bulk`, and the response is 200. The control trees are the
same on both sides.

The review is [REVIEW.md](REVIEW.md). One finding, latent on BASE and fixed by the change,
medium. Intended behavior confirmed. No unintended change. Three observations noted and not filed,
one of them about the agent: the `http_server_response` event on the two failing BASE requests
records status 200, because the action raised past the agent's hook, so the exception event and the
probe's logged 500 are the evidence, not that field.

**Which stage made the bug visible.** Stage 1 read the join and the bare column names, stage 4
said no ordinary trace reaches the service, stage 5 sent the request the PR description names and
watched the SELECT leave with the MySQL error on BASE and return a row on HEAD.

**Not an artifact of tracing.** The same probe with the agent disabled (`APPMAP=false`) on BASE:
`3 examples, 2 failures`, the same logged state, no recording written
(`files/evidence/base-noagent-probe.log`).

## What the environment could not show

Stripe is stubbed at the HTTP boundary. `product_title_query` with `query`, the other failing
combination the PR names, was not exercised. How often staff sent the failing combination in
production is outside the recording, though the PR description says it was a live failure.

## Tool limitations met

- The Ruby agent's request event records status 200 for a request whose action raised. The
  exception is in the trace, the status is not.
- `appmap sanitize` tokenizes the exception message with every other value, so the sanitized
  recordings show `ActiveRecord::StatementInvalid: <vNNN>`. The trees in `files/evidence` were
  printed from the raw recordings and keep the message.
- The sanitized recordings still carried `set-cookie` response headers. The copies here have the
  header removed.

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
                                    output, the compare output and the gold-trace change report
    files/tree.py                   prints the requests, token check, controller, service, purchases SELECTs,
                                    outbound HTTP and exceptions of a recording

Nothing here is sent to the upstream project. The setup and the probe are added on top of two of
its existing commits in a local clone.

## Reproduce the review

Needs Linux x86_64 with Docker, git, Ruby 3.4.3 with bundler, Node 22, Python 3, the AppMap CLI
and skills under `~/.appmap`, about 6 GB free, and network to github.com, rubygems.org, the npm
registry and Docker Hub. About 20 minutes with `RECORD=1`.

    git clone https://github.com/evlawler/goldtrace-examples
    cd goldtrace-examples/gumroad-admin-purchase-search-creator-filter-500
    RECORD=1 ./reproduce.sh

Expected: BASE `3 examples, 2 failures`, both combined requests `status: 500` with the MySQL
ambiguity in the tree. HEAD `3 examples, 0 failures`, both `status: 200, count: 1`. Gold traces
`0 changed`, and `covers` finding no baseline for the three names. Then `AGENT=0 ./reproduce.sh`
for the same BASE result with the agent disabled.

Repositories, commits and pull request numbers are named. The people who wrote them are not.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
