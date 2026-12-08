# Gumroad: one invalid owned record blocks account closure forever

<!-- cover:start -->
## At a glance

A seller whose profile section held a value the current schema refuses could never close their account: every attempt failed on the same row and nothing was deleted. PR 7889 lets closure skip validations on owned records. **Resiliency, data lifecycle, SQL, web requests.** Control: found blind on BASE; HEAD is the fix. The same probe found two novel neighbours (product creation and OAuth tokens).

![What goes wrong](diagrams/issue-flow.svg)

## What the recordings show

Every call, query and exception below is from the AppMap recordings committed in this folder. The boxes quote the source line behind each step. Drawn with the `appmap-diagram` skill from getappmap/skills; the notes behind them are in [`diagrams/`](diagrams/), so they can be drawn again.

**Before the fix** (BASE `63561f5c4`): a product delete inside closure raises `RecordInvalid` and the closure fails.

![sequence-base](diagrams/sequence-base.png)

**After the fix** (HEAD `eb57d3de6`): closure completes, owned records are soft-deleted and the public pages answer 404.

![sequence-head](diagrams/sequence-head.png)

## Reproduce it

```sh
./reproduce.sh            # rebuild both commits and compare the committed recordings
RECORD=1 ./reproduce.sh   # also re-run the tests and re-record
```

Full requirements and steps: [Reproduce the review](#reproduce-the-review).

---
<!-- cover:end -->

track          control, known defect, HEAD is the fix, found blind on BASE. The same probe made two
                   findings the PR did not fix, each its own novel case:
                   [`gumroad-oauth-token-outlives-closed-account`](../../gumroad-oauth-token-outlives-closed-account/)
                   [`gumroad-invalid-profile-section-blocks-product-create`](../../gumroad-invalid-profile-section-blocks-product-create/)
    upstream       antiwork/gumroad
    what it is     Creator commerce platform: products, posts, payouts, custom domains, a public API
                   under OAuth, self-serve account closure at POST /users/deactivate
    stack          Ruby 3.4, Rails, MySQL 8, Redis, Elasticsearch, MinIO (Docker), rspec with FactoryBot
    BASE           63561f5c4   main before the change (22 Sep 2026)
    HEAD           eb57d3de6   main after pull requests 7889 "Close an account whose owned records no
                               longer validate" and its follow-up 7892 "Keep account closure working with
                               invalid profile sections" (both merged 22 Sep 2026)
    bug documented pull request 7889, whose description measures a seller "whose closure has been stuck
                   for weeks" on one invalid draft post
    bug fixed      22 Sep 2026: `Deletable#mark_deleted!`, `BankAccount#mark_deleted!` and `Link#delete!`
                   take `validate:`, a new `User#soft_delete_owned_records!` passes `validate: false`
    kind           persistence: closure ran validating `save!` on rows it was deleting, one stale row
                   rolled the transaction back and every retry failed the same way
    queue          weekly scan of agent PRs (appmap-rules), gumroad row 7889, known-bug track

The review of HEAD against BASE is in [REVIEW.md](REVIEW.md), written as the review the pull request
would have received before merge. This README records how it was produced, one section per stage of
the [protocol](../../PROTOCOL.md). Closure of a seller with a stale profile section fails on BASE and
succeeds on HEAD. It is the seventh Gumroad case and reuses the rig from the first (7861): the same
`appmap.yml` and manifest, cherry-picked onto both commits, with two gold traces added for coverage.

## What the application does

A seller owns products (`links`), posts (`installments`), compliance infos, bank accounts, a custom
domain and profile sections (`seller_profile_sections`, a JSON column validated against a schema).
`POST /users/deactivate` calls `User#deactivate!`, which in one transaction soft-deletes the owned
records, frees the username, invalidates sessions and revokes the mobile app's OAuth tokens. The GDPR
erasure service has a second copy of the same list.

## Stage 0: prerequisites, before AppMap

Both worktrees build and answer a request without the agent: Docker services up, `bin/rspec` on a
request spec green, `bin/vite build --mode=test` run once per worktree (two earlier failures were the
shell missing mise's ruby on PATH, not the build). `files/evidence/*-noagent-probe.log` are the probe
runs with `APPMAP=false`, same outcomes as the agent runs.

## Stage 1: where the change is

`git diff 63561f5c4 eb57d3de6 -- app`: `app/models/user.rb` (`deactivate!`, new
`soft_delete_owned_records!`), `app/models/link.rb` (`delete!`, `clear_featured_product_sections!`,
`remove_from_profile_sections!`), `app/models/bank_account.rb`, `app/modules/deletable.rb`,
`app/services/gdpr_data_erasure_service.rb`. Five files, 41 insertions, 30 deletions.

## Stage 2: the baseline on BASE

The rig's two entries (license lookup, refund) recorded and stable. `covers` on the changed symbols
(`deactivate!`, `mark_deleted!`, `Link#delete!`, `invalidate_active_sessions!`, `BankAccount`,
`CustomDomain`, `SellerProfileProductsSection`) returned nothing, so the baseline did not reach the
change. Two entries were added from the project's own vocabulary, plain request specs against real
MySQL with time frozen as in the refund trace:

- `account-closure`: `spec/gold_traces/account_closure_gold_trace_spec.rb`, POST /users/deactivate for
  a seller with a live product and a purchase, a bank account, a custom domain and a draft post.
- `product-deletion`: `spec/gold_traces/product_deletion_gold_trace_spec.rb`, DELETE /links/:id for
  one of two products listed in a profile products section.

Both were found by `discover` on `spec/requests/settings/advanced_spec.rb` ("allows deletion", 2,990
events through Capybara) and `spec/requests/products/index_spec.rb` ("deletes a product", 4,205
events), then rewritten as request specs so the trace is the closure and not the browser. `check
--record` twice: "Checked 2 trace(s): suitable and stable across two recordings" on each side
(`files/evidence/*-gold-check.log`). After the additions every changed symbol is covered on both
sides (`files/evidence/covers-summary.txt`, `soft_delete_owned_records!` exists only on HEAD).

## Stage 3: apply the change

Same rig cherry-picked onto HEAD, same four entries recorded, same stability result.

## Stage 4: review the drift and the coverage

`review.mjs compare --base <BASE rig commit> --head <HEAD rig commit>`
(`files/evidence/compare/`): 1 of 4 traces changed, the account-closure trace. SQL: three queries
removed, `SELECT banks.* WHERE routing_number = ?`, `SELECT custom_domains.* WHERE deleted_at IS NULL
AND domain = ? LIMIT 1`, `SELECT links.* WHERE user_id = ?`, one added, `SELECT links.* WHERE user_id
= ? AND deleted_at IS NULL`. Table `banks` leaves the closure entirely. No API difference, no scanner
finding. That is the change in one line: the bank routing lookup and the custom-domain uniqueness
lookup are validations, and they no longer run at closure, and products are now selected by
`deleted_at` only (`Link.visible`) instead of every link.

## Stage 5: go deep on that area, on both branches

`spec/gold_traces/account_closure_owned_records_probe_spec.rb`, three scenarios, one seller with every
kind of owned record: live, purchase-disabled, banned, long-deleted and invalid products, a products
section and a featured section whose JSON carries a value the current schema refuses
(`default_product_sort: "obsolete"`), an invalid draft post, a bank account, a custom domain. The
probe records and prints, it does not assert, so it runs green on both sides and the difference is in
the output (`files/evidence/*-agent-probe.log`).

Scenario A, closure then the public pages:

    BASE  close: {status: 200, success: false, message: "We could not delete your account..."}
          user deleted=false, every owned record deleted=false, product page 301, purchase 404
    HEAD  close: {status: 200, success: true}
          user deleted=true, username freed, every owned record deleted=true, sections emptied,
          product page 404, profile 404, custom domain root 404

The BASE recording shows `SellerProfileProductsSection#shown_products=` then the rollback: the stale
section fails its schema validation inside `Link#delete!`'s `remove_from_profile_sections!`, and the
transaction is gone. The HEAD recording shows the same call chain with `save!(validate: false)` and
the deletes committed. Nothing in the BASE state changes, so the seller's retry meets the same row.

Scenarios B and C are the two novel cases linked in the header.

## Stage 6: compare and review

REVIEW.md, written from the compare, the probe recordings and the diff.

## What the environment could not show

Sidekiq runs in fake mode, so the queued jobs are read back by name and not executed. Stripe is not
called. The GDPR erasure path is covered by the PR's own specs and not by a probe here.

## Tool limitations met

The first HEAD `check --record` reported the license-lookup trace nondeterministic (ordering around
`open3` and JSON parsing) and passed on the next run. Cause not isolated, noted in
`files/evidence/head-gold-check1.log`.

## What is in this folder

    README.md, REVIEW.md
    files/base, files/head        appmap.yml, gold_traces/manifest.yaml (four entries), the four sanitized
                                  baselines, the two added gold-trace specs, the probe spec, the Gemfile.lock
                                  and setup patches for the rig
    files/evidence/compare        change-report.json, the diff sequence diagram, compare.log
    files/evidence/covers-summary.txt
    files/evidence/*-gold-check.log, *-gold-update.log
    files/evidence/*-agent-probe.log, *-noagent-probe.log
    files/evidence/probe-appmap-{base,head}   the scenario A recordings, sanitized (cookies redacted by
                                  files/redact_cookies.py), and their trees (files/tree.py)

## Reproduce the review

Clone antiwork/gumroad, `git worktree add` at 63561f5c4 and eb57d3de6, copy `files/<side>/` over each,
`bundle install`, services up, `bin/vite build --mode=test`, then in each worktree:

    node <skills>/appmap-gold-traces/assets/manage.mjs check --dir gold_traces --record
    node <skills>/appmap-gold-traces/assets/manage.mjs update --dir gold_traces --record
    APPMAP=true DISABLE_SPRING=1 bin/rspec spec/gold_traces/account_closure_owned_records_probe_spec.rb

Commit the rig on each side and run `review.mjs compare --base <base> --head <head>` from the HEAD
worktree.
