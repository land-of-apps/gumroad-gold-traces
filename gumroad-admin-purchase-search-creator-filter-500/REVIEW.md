# Gumroad PR #7880, reviewed from its runtime behavior

**Verdict: the PR fixes a defect that was live on base. On base, the admin purchase search with a
creator filter and a charge amount, or a creator filter and a purchase date, answers 500: the
recording shows `GET /internal/admin/purchases/search` passing the admin token check, entering
`Api::Internal::Admin::PurchasesController#search` and `AdminSearchService#search_purchases`, and
the one SELECT it issues, `FROM purchases INNER JOIN links ... WHERE links.user_id = ? AND (price_cents
between ? and ?)`, leaving with `ActiveRecord::StatementInvalid: Mysql2::Error: Column 'price_cents' in
where clause is ambiguous` (and `created_at` for the date filter). On head the same two requests
answer 200 with `count: 1` and the creator's purchase, and the predicate reads `purchases.price_cents`
and `purchases.created_at`. Each filter alone answers 200 with the same purchase on both sides, and
no token is 401 on both sides.** ⚫→✅ on the one finding, no 🔴.

| | |
| --- | --- |
| Upstream | [antiwork/gumroad#7880](https://github.com/antiwork/gumroad/pull/7880) "Qualify price_cents and created_at in the admin purchase search filters", squash-merged 2026-09-22 15:54 EDT as `33d51bbde` |
| Base (2026-09-22 15:45:35 EDT) | `f7da3e720`, main before the PR (its parent commit) |
| Head (2026-09-22 15:54:10 EDT) | `33d51bbde9ef63f278d44c76ee68966bd082a522`, main after the PR |
| Recorded on | 2026-09-23, both revisions on the same machine, same MySQL 8, Redis, Elasticsearch and MinIO containers, same agent, plus one base run with the agent disabled |
| Diff | 2 production lines in `app/services/admin_search_service.rb`: `"created_at between ? and ?"` and `"price_cents between ? and ?"` become `"purchases.created_at ..."` and `"purchases.price_cents ..."`. Plus two service spec examples |
| Stack | Ruby 3.4.3, Rails, MySQL 8 in Docker, rspec request specs, AppMap Ruby agent 1.1.1, AppMap CLI 3.203.0 |
| Recorded | Real `GET /internal/admin/purchases/search` on the API host with a real `AdminApiToken`, through routing, the token check, the controller, `AdminSearchService#search_purchases`, the SELECT against MySQL and the purchase serializer. One stub: WebMock answering Stripe's charge lookup, which the serializer makes for each result's risk level |

## The finding in one paragraph

`AdminSearchService#search_purchases` builds one relation from whichever filters are present. Two
filters join `links` (`creator_email` and `product_title_query`, via `purchases.joins(:link)`), and
two filters are raw SQL strings naming a bare column (`created_at between ? and ?` for
`transaction_date`, `price_cents between ? and ?` for `price`). `links` has both columns too, so as
soon as one filter from each pair is present MySQL refuses the statement. The controller maps the
request's `purchase_date` and `charge_amount` parameters onto those two service arguments, so the
request an admin makes to match a disputed charge, "this creator's purchases around $98.69",
could never run. The probe creates a seller with one product at 98.69 and one purchase of it,
plus an unrelated purchase, and asks the admin API for the creator's purchases by charge amount
and by date. On base both requests reach the service, issue the joined SELECT, and leave it with
the MySQL error, the response is 500 and nothing is returned. On head the SELECT names
`purchases.price_cents` and `purchases.created_at`, MySQL answers, the serializer runs and the
response is 200 with the one matching purchase. The same three filters alone answer 200 with
count 1 on both sides, so nothing about the individual filters changed.

Severity: medium. The consequence on base is an admin tool that fails with a server error for the
combination it exists to serve (creator plus amount, creator plus date), on every request, with no
partial result and no message beyond the 500. It is bounded to staff with an admin API token, it
reads and writes nothing else (a SELECT that never runs), and it does not touch any buyer or
seller path. The PR description says the same request had been failing in production and that a
fix for the date half was proposed in March and closed unreviewed, so the defect was live for at
least six months.

## The evidence

The probe fails on base and passes on head (`files/{base,head}/gold_traces/evidence/probe.log`):

```
BASE  probe creator_email+charge_amount: {status: 500, count: nil, ids: []}
      probe creator_email+purchase_date: {status: 500, count: nil, ids: []}
      probe controls: {creator_email: {status: 200, count: 1}, charge_amount: {status: 200, count: 1}, purchase_date: {status: 200, count: 1}, no_token: 401}
      3 examples, 2 failures
HEAD  probe creator_email+charge_amount: {status: 200, count: 1, ids: ["788529152"]}
      probe creator_email+purchase_date: {status: 200, count: 1, ids: ["1056964608"]}
      probe controls: {creator_email: {status: 200, count: 1}, charge_amount: {status: 200, count: 1}, purchase_date: {status: 200, count: 1}, no_token: 401}
      3 examples, 0 failures
```

Each line is logged from the response before the assertions run, so a failing assertion does not
erase it. The ids on head are the probe purchase's `external_id_numeric`, the form the API returns, and
they differ per run because the row id does.

The request path from the recordings (`files/evidence/{base,head}-tree.txt`, from `files/tree.py`),
the creator plus charge-amount request:

    BASE  HTTP GET /internal/admin/purchases/search
            AdminApiToken.authenticate
            Api::Internal::Admin::PurchasesController#search
              AdminSearchService#search_purchases
              SQL SELECT purchases JOIN links WHERE links.user_id = 58 AND purchases.stripe_fingerprint IS NOT NULL
                                              AND (price_cents between '7401' and '12336') ORDER BY purchases.created_at DESC LIMIT 26
              !! ActiveRecord::StatementInvalid: Mysql2::Error: Column 'price_cents' in where clause is ambiguous
          (no serializer, no Stripe lookup. The response the probe logged is 500)

    HEAD  HTTP GET /internal/admin/purchases/search
            AdminApiToken.authenticate
            Api::Internal::Admin::PurchasesController#search
              AdminSearchService#search_purchases
              SQL SELECT purchases JOIN links WHERE links.user_id = 49 AND purchases.stripe_fingerprint IS NOT NULL
                                              AND (purchases.price_cents between '7401' and '12336') ORDER BY purchases.created_at DESC LIMIT 26
              SQL SELECT purchases JOIN links WHERE ... AND purchases.id = 31 ...             the serializer's reload
              Radar::ChargeRiskLevelService.fetch_bulk                                      the Stripe lookup
          -> 200

The date request has the same shape with `created_at`. The `price_cents` window `7401..12336` is
the service's 75% to 125% band around 98.69, unchanged by the PR. The three single-filter
controls have identical trees on both sides: the creator filter's SELECT joins `links` and has no
raw predicate, the amount and date filters have the raw predicate and no join, so neither pair's
condition is met.

The same probe with the agent disabled (`APPMAP=false`) on base: `3 examples, 2 failures`, the
same logged state, no recording written (`files/evidence/base-noagent-probe.log`). The base
failures are assertions on the responses, not on a trace.

## Intended, confirmed by a recording ✅

- `creator_email` with `charge_amount` and `creator_email` with `purchase_date` each answer 200
  with the creator's one matching purchase and exclude the unrelated purchase. The SELECT reads
  `purchases.price_cents` and `purchases.created_at`.
- The join, the `stripe_fingerprint IS NOT NULL` guard, the 75% to 125% window, the two-day date
  window, the ordering and the limit are the same statement on both sides apart from the two
  qualifiers, as the PR says.
- The single-filter requests and the unauthenticated request are unchanged: 200 with count 1 and
  401.

## Unintended 🔴

None. The control recordings are the same on both sides, and the gold traces report no drift.

## Seen but not claimed

- The recording's `http_server_response` on the two failing base requests carries status 200 with
  no headers, although the response the probe read was 500. The Ruby agent's request hook sits
  inside Rails' exception handling, so when the action raises past it the agent has no status to
  record and writes the default. The exception event on `search_purchases` and the probe log are
  the evidence for the 500, not that field. Worth a note to the agent maintainers.
- The PR also names `product_title_query` with `query` as a failing combination. It was not
  exercised. The same two predicates and the same join are on that path, so the fix covers it,
  but this review has no recording of it.
- `AdminApiToken.authenticate` is the only authorization step recorded before the search runs.
  The no-token control answers 401 before the controller on both sides.

## Security

Nothing changes in who may call the endpoint or what it returns for an authorized caller. The
fix removes a server error on an admin-only read, and the error message on base named a column, not
data. No new query, no new write.

## Coverage and limits

- Two gold traces (the license-key lookup request and the ordinary refund under frozen time), both
  stable across two recordings on both revisions (`Checked 2 trace(s): suitable and stable`).
  The compare between the revisions reports `Traces: 0 changed, 0 new, 0 removed. SQL: 0 new
  queries, 0 removed. API: no breaking change.` `covers --name` for `AdminSearchService`,
  `search_purchases` and `Admin::PurchasesController`: `No baseline runs a code object matching`
  each. The changed code is reached by no ordinary gold trace, so the probe is the gold trace for
  this area. The project's own tests for the change are service specs
  (`spec/services/admin_search_service_spec.rb`) that call the service directly, not the route.
- The Stripe charge lookup the serializer makes for each result is stubbed with WebMock at the
  HTTP boundary. It only runs once a result exists, so it is absent from the base failure trees
  and present on head and on every control.
- `appmap sanitize` tokenizes the exception message along with every other value, so the
  sanitized recordings under `files/*/gold_traces/evidence/probe` show the exception class and
  `<vNNN>` for the message. The message is preserved in `files/evidence/base-tree.txt`, printed
  from the recordings before sanitizing.
- `product_title_query` with `query`, and the other filters (`last_4`, `card_type`,
  `expiry_date`), were not exercised. `last_4` is the only other raw predicate (`card_visual = ?`)
  and `links` has no `card_visual` column, so it has no ambiguity to show.

## Reproduce

`reproduce.sh` in this directory: lays the recording setup, manifest, baseline and probe onto
both commits in a local clone, runs the probe on each (with `RECORD=1`, re-records the gold
traces and runs `covers`), prints the logged state and the request trees, and compares the
committed gold traces between the sides. `AGENT=0` runs the probe with the agent disabled.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
