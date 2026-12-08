# Gumroad: refunding a purchase that was never marked successful sends the Stripe refund, then rolls back the record of it

<!-- cover:start -->
## At a glance

Refunding a purchase that was charged but never marked successful sent the refund to Stripe, then crashed looking up the seller's balance (`to_date` on nil). The database rolled back the refund record and the balance debit, so the money left on Stripe while Gumroad recorded nothing. PR 7861 fixed it. **Payments, resiliency, SQL, outside service (Stripe).** Control: found blind on BASE; HEAD is the fix.

![What goes wrong](diagrams/issue-flow.svg)

## What the recordings show

Every call, query and exception below is from the AppMap recordings committed in this folder. The boxes quote the source line behind each step. Drawn with the `appmap-diagram` skill from getappmap/skills; the notes behind them are in [`diagrams/`](diagrams/), so they can be drawn again.

**Before the fix** (BASE `7ec34b44b`): Stripe refunds, then the balance lookup raises and everything Gumroad wrote is rolled back.

![sequence-base](diagrams/sequence-base.png)

**After the fix** (HEAD `b3a957a66`, PR 7861): the seller's balance is found and debited, and the refund is kept.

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
    what it is     Creator commerce platform: products, purchases, payouts, refunds, seller balances
    stack          Ruby 3.4, Rails, MySQL 8, Redis, Elasticsearch, MinIO (all in Docker), rspec with
                   FactoryBot and VCR cassettes for Stripe
    BASE           7ec34b44b   main before the change (committed 2026-09-21 21:55 EDT)
    HEAD           b3a957a66   main after the change, the squash merge of pull request 7861 (2026-09-21 22:31 EDT)
    bug documented pull request 7861 "Fix 500 on refund when the purchase was never marked successful",
                   an agent-authored PR; the title names the 500, not what is left behind
    bug fixed      21 Sep 2026, pull request 7861, `succeeded_at&.to_date` with the dated lookup skipped when nil
    kind           crash after an external side effect: the processor refund is issued, the accounting
                   transaction that records it raises and rolls back
    queue          weekly scan of agent PRs (appmap-rules), gumroad row 7861, known-bug track

The review of HEAD against BASE is in [REVIEW.md](REVIEW.md), written as the review the pull
request would have received before merge. This README records how it was produced, one section
per stage of the [protocol](../PROTOCOL.md). The defect is present on BASE and gone on HEAD, and
the review says more than the PR does: not only a 500, but a Stripe refund with no refund row,
no balance debit and `stripe_refunded` still false. It is the first Gumroad case and sets up the
rig the later ones reuse.

## What the application does

A `Purchase` goes through `process!` (the charge, giving it a `stripe_transaction_id`) and then
`mark_successful!` (which stamps `succeeded_at`). A refund by the seller or an admin calls
`Purchase#refund_and_save!`: it checks the refundable amount and, for sellers, the unpaid
balance, calls `ChargeProcessor.refund!` (Stripe), then inside a database transaction creates the
`Refund`, a `BalanceTransaction` that debits the seller, finds the seller `Balance` to debit
(`BalanceTransaction#find_or_create_balance`, by the purchase's `succeeded_at` date, falling back
to the earliest unpaid balance), marks the purchase `stripe_refunded` and books the fee-retention
credit. Sellers are paid from `balances`, so the debit is what keeps the payout right.

## Stage 0: prerequisites, before AppMap

- Build: `bundle install`, `npm install`, `npx vite build --mode=development` (the first Vite run
  hit an esbuild syntax error in one page and left the manifest short, the second completed; no
  source changed). `RAILS_ENV=test bin/rails db:prepare` against MySQL in Docker.
- The project's own tests: `bin/rspec spec/requests/authentication_spec.rb`, 9 examples, 0
  failures, against the real database.
- App starts and answers a real request: `bin/rails s`, `GET /` 200 (after the Vite manifest was
  complete; the first attempt was a 500 on the missing `entrypoints/design.ts`).
- The recorded tests reach the code without mocks: the request spec has no `webmock`,
  `stub_request` or `allow(`. Stripe calls in the refund specs are replayed from the project's
  VCR cassettes, which run the application's processor code against a recorded reply.
- Tool download: AppMap CLI 3.203.0 at `~/.appmap/bin/appmap`, `appmap` gem 1.1.1.

All held, so AppMap was set up.

## Stage 1: where the change is

The PR is one production hunk in `BalanceTransaction#find_or_create_balance`, the `refund`
branch: `refund.purchase.succeeded_at.to_date` becomes `succeeded_at&.to_date`, and the dated
lookup runs only when there is a date, else `unpaid_balances.first`. The PR adds a 31-line model
spec for it. The condition for the branch to matter is a refund of a purchase with a charge and
no `succeeded_at`, which the app produces when a purchase is charged and never marked successful.
This knowledge chose BASE and HEAD and the probe's shape, and was used again only at stage 6 to
judge the result.

## Stage 2: the baseline on BASE

**Recording depth.** `appmap.yml` (`files/base/appmap.yml`) records `app` and `lib` with the
Ruby agent's SQL and HTTP hooks, and excludes the builtin and framework noise the first
recordings were full of (`String#unpack`, `Logger::LogDevice#write`, callback sequences, cookie
and session `[]`, `Feature.active?`, the Flipper adapter). The JSON builtin hooks could not be
excluded by name and were left.

**Choosing entries.** `gold_traces/manifest.yaml` went through four candidate sets before two
entries passed `check --record` (two recordings each, same behavioral digest). What failed and
why is in the manifest's comments: controller specs record the route as an object id; Capybara
request specs drift in ordering; one admin request spec fails at this commit; tests that create
a taxonomy take a `GET_LOCK` with a random alias; and rows updated in the second they were
created omit `updated_at` from the UPDATE on one run and not the other. The refund entry is a
dedicated spec under `spec/gold_traces` that mirrors the project's own refund test and freezes
time, which made it stable.

**What was recorded.** Two gold traces on BASE: the license-key lookup request (746 events, 50
SQL, 1 HTTP, real routing, controller, purchase lookup, mail enqueue) and the ordinary refund
(684 events, 96 SQL, `refund_and_save!` through `BalanceTransaction.create!`,
`find_or_create_balance`, the balance UPDATE, the fee-retention credit). Both carry application
functions with parameters, not only framework calls.

## Stage 3: apply the change

A worktree at HEAD with the same setup, manifest, baseline and probe commits cherry-picked on.
`check --record` there passed on the second run; the first flagged the license lookup as
nondeterministic because the fresh worktree's first test run spawned a subprocess (Vite's
asset check) and opened an extra database connection, a warm-up effect that did not recur.
`update` on HEAD: `Blessed 0, seeded 0, unchanged 2 (of 2)`.

## Stage 4: review the drift and the coverage

`review.mjs compare` between the two baseline commits: `Traces: 0 changed, 0 new, 0 removed. SQL:
0 new queries, 0 removed. API: no breaking change.` `covers --name BalanceTransaction`: 1 of 2
baselines runs `find_or_create_balance` (the refund gold trace), so the changed function is
reached but the changed branch is not: the gold refund has `succeeded_at` set. That gap named the
probe.

## Stage 5: go deep on that area, on both branches

`files/base/spec/gold_traces/refund_unmarked_purchase_probe_spec.rb` (identical on HEAD): a
seller with a 200-cent balance, a purchase created in progress with `succeeded_at: nil` (the
factory stamps it otherwise, which the first version of the probe learned the hard way), charged
with `process!` and not marked successful, then `refund_and_save!(seller_id)` under the same
cassette as the gold refund. A pass-through spy counts `ChargeProcessor.refund!` calls. The probe
rescues whatever the refund raises, reads back `stripe_refunded`, the refund rows, the
refund-linked balance transactions and the balance amount, logs them, and then asserts the
intended outcome: true, one processor call, refunded, one row each, balance 183.

BASE: `1 example, 1 failure`, `NoMethodError: undefined method 'to_date' for nil` at
`balance_transaction.rb:268`, persisted state `stripe_refunded false, refund_rows 0,
balance_transactions 0, balance 200` after one processor call. HEAD: `1 example, 0 failures`,
`stripe_refunded true, 1, 1, 183`.

## Stage 6: compare and review

The two probe recordings (`files/evidence/{base,head}-tree.txt`) are identical through
`ChargeProcessor.refund!`, the `SAVEPOINT`, the `refunds` INSERT and the `balance_transactions`
INSERT, and diverge inside `find_or_create_balance`: BASE raises there, the exception is visible
on the return of each of six frames, `ROLLBACK TO SAVEPOINT` follows, 276 events. HEAD continues
into the balance UPDATE, the purchase UPDATE, the credit and its balance transaction, `RELEASE
SAVEPOINT`, 666 events.

The review is [REVIEW.md](REVIEW.md). One finding, latent on BASE and fixed by the change,
medium (the PR says 500; the traces say money moved at the processor with the record rolled
back). Intended behavior confirmed. No unintended change. No security decision on the path. Two
observations on both sides noted and not filed (processor-before-database ordering, a rescued
`JSON::ParserError` in the analytics cache).

**Which stage made the bug visible.** Stage 4 said the changed function is covered and the
changed branch is not, stage 1 said what the branch's condition is, stage 5 built it. The BASE
gold trace is faithful and says nothing wrong: an ordinary refund is fine on both sides. Reading
the persisted state before asserting is what turned "500" into "processor refunded, nothing
recorded".

**Not an artifact of tracing.** The same probe with the agent disabled (`APPMAP=false`, no recording written) on BASE: `1 example, 1
failure`, the same message and line, the same persisted state
(`files/evidence/base-noagent-probe.log`, `base-noagent-persisted-state.txt`).

## What the environment could not show

Stripe is a cassette, so the processor's own behavior on the retry (already refunded) and the
webhook that could reconcile the purchase later are read from source, not recorded. One purchase
shape only (Stripe, full refund by the seller, no tax, no affiliate, no merchant account). The
HTTP layer above `refund_and_save!` (seller dashboard, admin API, API v2) was not recorded for
the probe; the 500 in the PR's title is the controllers' handling of the exception seen here.

## Tool limitations met

- Four candidate sets before a stable manifest; each failure mode is written in the manifest's
  comments so the next Gumroad case starts from them. The frozen-time trap (same-second
  `updated_at`) will hit any Rails project's create-then-update tests.
- `check --record` on a fresh worktree can flag warm-up work (a subprocess spawn, an extra
  connection) as nondeterminism on its first run; the second run was clean.
- Ruby builtin hooks (JSON generate and parse) cannot be excluded by `Class#method` name.
- `sanitize` in CLI 3.203.0 takes files as positional arguments and `-o` for the output
  directory, not `--appmap-dir`.

## What is in this folder

    REVIEW.md                       the AppMap behavioral review, findings first
    reproduce.sh                    lays files/base and files/head onto the two commits, runs the probe on
                                    each, prints persisted state and trees, compares gold traces and probes
                                    (RECORD=1 re-records the baselines, AGENT=0 is the agent-disabled control)
    files/base, files/head          everything added on top of each commit: appmap.yml, Gemfile line and
                                    Gemfile.lock patch, .gitignore and .gitattributes lines, gold_traces
                                    (manifest, two baseline recordings), the refund gold spec and the probe,
                                    plus gold_traces/evidence/probe with the sanitized probe recording, the
                                    rspec log and the persisted state read from MySQL
    files/evidence/                 refund trees of both recordings (tree.py), the no-agent BASE run
    files/tree.py                   prints the refund path, write statements and exceptions of a recording

Nothing here is sent to the upstream project. The setup and the probe are added on top of two of
its existing commits in a local clone.

## Reproduce the review

Needs Linux x86_64 with Docker, git, Ruby 3.4.3 with bundler, Node 22, the AppMap CLI and skills
under `~/.appmap`, about 6 GB free, and network to github.com, rubygems.org, the npm registry and
Docker Hub. About 20 minutes with `RECORD=1`, most of it two `bundle install` and the database
prepare.

    git clone https://github.com/evlawler/goldtrace-examples
    cd goldtrace-examples/gumroad-refund-of-unmarked-purchase-rolls-back-after-stripe-refund
    RECORD=1 ./reproduce.sh

Expected: BASE `1 example, 1 failure` with `NoMethodError: undefined method 'to_date' for nil`
and `stripe_refunded: false, refund_rows: 0, balance_transactions: 0, balance_amount_cents: 200`;
HEAD `1 example, 0 failures` and `true, 1, 1, 183`; gold traces `0 changed`; the probe compare
showing the BASE recording ending in `ROLLBACK TO SAVEPOINT`. Then `AGENT=0 ./reproduce.sh` for
the same BASE result with the agent disabled.

Repositories, commits and pull request numbers are named. The people who wrote them are not.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
