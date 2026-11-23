# Gumroad PR #7861, reviewed from its runtime behavior

**Verdict: the PR closes a latent defect that was live on base, and the defect is worse than
its title says. When a purchase was charged (it carries a `stripe_transaction_id`) but never
marked successful (`succeeded_at` is nil), a refund on base sends the refund to Stripe first and
then raises `NoMethodError: undefined method 'to_date' for nil` while looking for the seller
balance to debit. The database transaction rolls back: the `refunds` row and the
`balance_transactions` row written a moment earlier are gone, `purchases.stripe_refunded` stays
false and the seller's unpaid balance is untouched, while the money has already left at the
processor. Head matches the balance by date only when there is one and otherwise takes the
earliest unpaid balance; the same refund then commits the refund row, the balance transaction,
the fee-retention credit and the balance debit, and returns true.** ⚫→✅ on the one finding,
no 🔴.

| | |
| --- | --- |
| Upstream | [antiwork/gumroad#7861](https://github.com/antiwork/gumroad/pull/7861) "Fix 500 on refund when the purchase was never marked successful", squash-merged 2026-09-21 22:31 EDT as `b3a957a66` |
| Base (2026-09-21 21:55 EDT) | `7ec34b44b`, main before the PR (the previous commit on main, #7840) |
| Head (2026-09-21 22:31 EDT) | `b3a957a6675fbea303ea1ac8ef556530450c02ca`, main after the PR |
| Recorded on | 2026-09-22, both revisions on the same machine, same MySQL 8, Redis, Elasticsearch and MinIO containers, same agent, plus one base run with no agent |
| Diff | 1 production file, +4/-1: `BalanceTransaction#find_or_create_balance`, the `refund` branch, `refund.purchase.succeeded_at.to_date` becomes `succeeded_at&.to_date` with the date lookup skipped when it is nil. Plus 31 lines of model spec |
| Stack | Ruby 3.4.3, Rails, MySQL 8 in Docker, rspec, AppMap Ruby agent 1.1.1, AppMap CLI 3.203.0 |
| Recorded | `Purchase#refund_and_save!` on a real purchase row against the real database, Stripe replayed from the project's own VCR cassette. The only stub is a pass-through spy counting calls to `ChargeProcessor.refund!`; it calls the original |

## The finding in one paragraph

A seller has an unpaid balance of 200 cents. A purchase of one of their products is created in
progress, charged through `Purchase#process!` (it gets a `stripe_transaction_id`), and is never
marked successful, so `succeeded_at` is nil. That is the shape the PR names: in the app only the
successful transition stamps `succeeded_at`, and a purchase can carry a charge without it. The
seller refunds it: `refund_and_save!(seller_id)`. On both sides the method checks the refundable
amount and the seller's balance, then calls `ChargeProcessor.refund! → StripeChargeProcessor#refund!
→ get_refund` (one call, counted by the spy). Then `refund_purchase!` opens `SAVEPOINT
active_record_1`, inserts the `refunds` row, and in `decrement_balance_for_refund_or_chargeback!
→ process_refund_or_chargeback_for_purchase_balance → BalanceTransaction.create!` inserts the
`balance_transactions` row and calls `update_balance! → find_or_create_balance`. On base that
call raises `NoMethodError` (`balance_transaction.rb:268`), the exception climbs six frames,
`ROLLBACK TO SAVEPOINT active_record_1` runs, and the caller gets the exception. What is left in
the database: `stripe_refunded false`, 0 refund rows, 0 balance transactions, balance still 200,
after one processor refund call. On head `find_or_create_balance` returns the seller's balance,
`UPDATE balances` and `UPDATE balance_transactions` follow, then `UPDATE purchases
(stripe_refunded, purchase_refund_balance_id)`, `Credit.create_for_refund_fee_retention!` with
its own balance transaction, `RELEASE SAVEPOINT`, and the method returns true: `stripe_refunded
true`, 1 refund row, 1 refund-linked balance transaction, balance 183.

Severity: medium. The response to the seller or admin is a 500 (the PR title), but the recorded
consequence is a processor refund with no record of it: the buyer has their money back, the
purchase still shows as not refunded, and the seller's balance is not debited, so their next
payout is high by the refunded amount. Retrying from the app does not repair it: `refund_and_save!`
issues the Stripe refund before the database work, and its `rescue ChargeProcessorAlreadyRefundedError`
turns the second attempt into "already refunded" (that path is read from the source, not
recorded here). Reconciliation would depend on the Stripe refund webhook path
(`Charge::Refundable`), which was not exercised.

## The evidence

The probe fails on base and passes on head (`files/{base,head}/gold_traces/evidence/probe/rspec.log`):

```
BASE  1 example, 1 failure
      NoMethodError: undefined method 'to_date' for nil
      app/models/balance_transaction.rb:268:in 'block in BalanceTransaction#find_or_create_balance'
      app/models/balance_transaction.rb:254:in 'BalanceTransaction#find_or_create_balance'
      app/models/balance_transaction.rb:218:in 'block in BalanceTransaction#update_balance!'
HEAD  1 example, 0 failures
```

The state read back from MySQL after the call, before any assertion
(`files/{base,head}/gold_traces/evidence/probe/persisted-state.txt`):

| | base | head |
| --- | --- | --- |
| `ChargeProcessor.refund!` calls | 1 | 1 |
| `purchases.stripe_refunded` | false | true |
| `refunds` rows for the purchase | 0 | 1 |
| `balance_transactions` rows linked to the refund | 0 | 1 |
| `balances.amount_cents` (seller, started at 200) | 200 | 183 |

The refund path from the recordings (`files/evidence/{base,head}-tree.txt`, from
`files/tree.py`), the part where they diverge:

    Purchase::Refundable#refund_and_save!
      ChargeProcessor.refund!  ->  StripeChargeProcessor#refund!  ->  #get_refund      both sides
      Purchase#refund_purchase!
        SQL SAVEPOINT active_record_1
        SQL INSERT INTO `refunds` ...
        Purchase#decrement_balance_for_refund_or_chargeback!
          Purchase#process_refund_or_chargeback_for_purchase_balance
            BalanceTransaction.create!
              SQL INSERT INTO `balance_transactions` ...
              BalanceTransaction#update_balance!
                BalanceTransaction#find_or_create_balance
    BASE            !! NoMethodError                 (and up through each of the six frames)
        SQL ROLLBACK TO SAVEPOINT active_record_1
      !! NoMethodError                                                    276 events, 44 SQL

    HEAD            SQL UPDATE `balances` SET amount_cents = ?, holding_amount_cents = ? ...
                    SQL UPDATE `balance_transactions` SET balance_id = ? ...
            SQL UPDATE `purchases` SET stripe_refunded = ?, purchase_refund_balance_id = ? ...
        Purchase#mark_product_purchases_as_refunded!
        Credit.create_for_refund_fee_retention!
          SQL INSERT INTO `credits` ...
          BalanceTransaction.create!  ->  update_balance!  ->  find_or_create_balance
            SQL UPDATE `balances` ...
        SQL RELEASE SAVEPOINT active_record_1
        Purchase#disable_attached_license_if_fully_refunded!                666 events, 94 SQL

The same probe with the agent disabled (`APPMAP=false`, no recording written) on base: `1 example, 1 failure`,
the same `NoMethodError` at the same line, the same persisted state
(`files/evidence/base-noagent-probe.log`, `base-noagent-persisted-state.txt`). The base failure
is an assertion on the return value and the database rows, not on a trace.

## Intended, confirmed by a recording ✅

- With `succeeded_at` nil, head's `find_or_create_balance` returns the seller's existing unpaid
  balance (the `unpaid_balances.first` fallback that base already had for the case where the
  dated lookup finds nothing) and the refund debits it: balance 200 to 183, the same amount the
  gold trace's ordinary refund moves.
- The ordinary refund (purchase marked successful, `succeeded_at` set) is unchanged: the
  `refund` gold trace recorded on head has the same behavioral digest as base
  (`Blessed 0, seeded 0, unchanged 2 (of 2)`), so the dated lookup still runs and still finds
  the balance by the purchase date.
- Everything before `find_or_create_balance` is identical on both sides: the same refundable-amount
  and balance checks, the same single processor refund call, the same `refunds` and
  `balance_transactions` inserts.

## Unintended 🔴

None. The diff touches one branch of one method, and the two recordings are identical up to that
call. On head the extra work after it (`UPDATE purchases`, the fee-retention `credits` row and
its balance transaction, the license check) is what a refund does on the gold trace too.

## Seen but not claimed

- The order inside `refund_and_save!`, processor refund first and database writes after, is what
  turns any exception in the accounting path into money moved with no record. The PR fixes one
  such exception; the ordering is on both sides and outside the PR's behavior, so it is noted,
  not filed.
- A `JSON::ParserError` is raised and rescued inside `Purchase#update_creator_analytics_cache`
  on head after the refund commits (it does not run on base because the refund never gets that
  far). It is caught inside the app and does not change the result; not investigated further.

## Security

Nothing on the path is an authn/authz decision. `refund_and_save!` is reached from the seller's
dashboard, the admin purchase API and the public API v2 sales endpoint, all of which
authenticate before calling it and none of which changed.

## Coverage and limits

- Two gold traces: the license-key lookup request (real routing, controller, purchase lookup and
  mail enqueue) and the ordinary refund under frozen time. Both stable across two recordings on
  both revisions (`check --record`, then `update`, `unchanged 2`). The compare between the
  revisions reports `0 changed, 0 new, 0 removed`: the changed line is in a branch no ordinary
  refund enters, which is why `covers` (one baseline reaches `find_or_create_balance`) plus the
  diff named the probe.
- One purchase shape: Stripe, single purchase, full refund by the seller, no tax, no affiliate,
  no merchant account. Partial refunds, PayPal, combined charges and admin or fraud refunds of
  an unmarked purchase were not exercised; they share the `find_or_create_balance` call.
- Stripe is replayed from the project's cassette (`PurchaseRefunds/refund_purchase/updates_balance_of_seller_and_paid_downloads`),
  so `StripeChargeProcessor#refund!` runs the application code but the network reply is
  recorded, and the trace shows no HTTP client event.
- The retry outcome (`ChargeProcessorAlreadyRefundedError`) and the Stripe webhook reconciliation
  are read from the source and stated as such.
- The head baseline files under `files/head/gold_traces/baseline` are byte-identical to base's:
  `update` on head found both traces unchanged and left them.

## Reproduce

`reproduce.sh` in this directory: lays the recording setup, manifest, baseline and probe onto
both commits in a local clone, runs the probe on each (with `RECORD=1`, re-records the gold
traces too), prints the persisted state and the refund trees, and compares the committed gold
traces and the probe recordings between the sides. `AGENT=0` runs the probe with the agent disabled.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
