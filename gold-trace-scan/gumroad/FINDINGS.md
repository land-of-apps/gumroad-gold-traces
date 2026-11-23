# AppMap Behavioral Scan · antiwork/gumroad

**Revision:** `e33840b` Pull MinIO from Chainguard's public registry (#7932) · **Date:** 2026-09-25 · **Scope:** two budgeted passes of 12 probes each over the components above the cut in `score.md`. Pass 1 took the first six components, pass 2 took the next five

**Method:** gold traces at one revision, 5 committed plus 24 probes added by this
scan, read against stated intent. The full invocation is at the end of the report.

> ⚠️ **How this scan works.** Recorded test runs (every function call, SQL statement,
> HTTP request and exception a test produced) were made on this one revision of
> Gumroad and read for behavior that does not match what the code is meant to do.
> Nothing is compared with an earlier revision, so every finding here exists on this
> revision as it stands. Caveats, once: the database is MySQL in a container and the
> file store is MinIO, so signed URLs point at localhost. Private controller methods
> (Rails `before_action` callbacks such as `check_permissions`) are not in the
> recordings, so their presence is read from the HTTP status and the calls that follow
> them. Checkout with a live Stripe intent, payouts execution, webhooks, subscriptions
> and OAuth issuance were not reached in either budget and are the top of the backlog.

## Summary

| Severity | Findings | Action required |
| --- | --- | --- |
| 🔴 High | 2 | Put `media_urls` and `smil` behind the same refund check as the download page. |
| 🟡 Medium | 0 | |
| 🟢 Low | 3 | Decide whether the v2 API's 200-with-error contract stays. Move the two team invitation mail enqueues after commit, and repeat the invitation state check under the lock. |

Not release blocking on its own, but a refunded buyer keeps working links to the
files they were refunded for until findings 1 and 2 are fixed. Fix both in one change:
add `smil` and `media_urls` to the `check_permissions` list. Findings 4 and 5 came
from pass 2 and are both in `Settings::Team::InvitationsController`.

## Findings

### 1 · 🔴 HIGH · A refunded purchase must be refused on the media URL route as it is on the download page

**Where:** [app/controllers/url_redirects_controller.rb:15](https://github.com/antiwork/gumroad/blob/e33840b5766aa2eb25857854436bb635ddc48d7a/app/controllers/url_redirects_controller.rb) `check_permissions` before_action list, [url_redirects_controller.rb:369](https://github.com/antiwork/gumroad/blob/e33840b5766aa2eb25857854436bb635ddc48d7a/app/controllers/url_redirects_controller.rb) `UrlRedirectsController#media_urls` · **Introduced in:** `cbe43b832` (public initial commit, 2025-04-03, the defect predates the open history) ·
**Evidence:** `Probe: content delivery after refund refuses the media urls for a refunded purchase`

**In plain English.** After a buyer is refunded, Gumroad closes the download page for
that purchase: opening it answers "not found". The buyer content page also asks a
second route, `/media_urls/<token>`, for the direct play and download links of each
file. That second route does not look at the refund. It hands back a freshly signed
file link, so a refunded buyer, or anyone holding the old page in a tab, can keep
fetching the product.

```
GET /r/<token>                        GET /media_urls/<token>?file_ids[]=…
  fetch_url_redirect                    fetch_url_redirect
  check_permissions                     (no check_permissions)
    purchase.stripe_refunded -> 404       UrlRedirectsController#media_urls
                                            UrlRedirect#alive_product_files
                                            UrlRedirect#signed_location_for_file
                                              signed_download_url_for_s3_key_and_filename
                                              HEAD <object store>  -> 200
                                          HTTP 200  {"<file id>": ["/r/…/stream.smil",
                                                                    "<signed URL>"]}
```

**Expected.** Once the purchase is refunded, `/media_urls/<token>` answers like the
download page and carries no file location in the body.

**Actual.** The person gets a JSON body with a signed download URL for each file. In
the recording, `#342 UrlRedirectsController#media_urls` runs with no permission frame
before it, calls `#397 UrlRedirect#signed_location_for_file` and
`#434 SignedUrlHelper#signed_download_url_for_s3_key_and_filename`, and the request
ends `HTTP 200`. The sibling recording for `GET /r/{id}` on the same refunded purchase
ends `HTTP 404` with none of those calls. Rule R1.1, a check present on one route and
absent on a sibling.

**Done when.** The probe `refuses the media urls for a refunded purchase` in
`spec/gold_traces/content_delivery_probe_spec.rb` passes with its `pending` marker
removed, its recording shows a non-200 response and no call to
`UrlRedirect#signed_location_for_file`, and the download page recording still shows
`404`.

**Next action.** `appmap-scan accept refunded-purchase-media-urls-still-served` or
`appmap-scan dismiss refunded-purchase-media-urls-still-served --reason "…"`.

### 2 · 🔴 HIGH · A refunded purchase must be refused on the streaming manifest route as it is on the download page

**Where:** [app/controllers/url_redirects_controller.rb:15](https://github.com/antiwork/gumroad/blob/e33840b5766aa2eb25857854436bb635ddc48d7a/app/controllers/url_redirects_controller.rb) `check_permissions` before_action list, [url_redirects_controller.rb:213](https://github.com/antiwork/gumroad/blob/e33840b5766aa2eb25857854436bb635ddc48d7a/app/controllers/url_redirects_controller.rb) `UrlRedirectsController#smil`, [url_redirects_controller.rb:25](https://github.com/antiwork/gumroad/blob/e33840b5766aa2eb25857854436bb635ddc48d7a/app/controllers/url_redirects_controller.rb) `after_action create_consumption_event!` · **Introduced in:** `cbe43b832` (public initial commit, 2025-04-03) ·
**Evidence:** `Probe: content delivery after refund refuses the streaming manifest for a refunded purchase`

**In plain English.** Video products stream through a manifest file at
`/r/<token>/<file>/stream.smil`. The download page for a refunded purchase is closed,
but the manifest route for the same purchase still answers with the video location.
It also records a "watch" event against the refunded purchase, so the seller's
analytics and the dispute evidence log show the refunded buyer as still watching.

```
GET /r/<token>                        GET /r/<token>/<file>/stream.smil
  fetch_url_redirect                    fetch_url_redirect
  check_permissions                     mark_rental_as_viewed
    purchase.stripe_refunded -> 404     (no check_permissions)
                                        UrlRedirectsController#smil
                                          UrlRedirect#smil_xml_for_product_file -> <smil>…
                                        HTTP 200
                                        after_action create_consumption_event!
                                          ConsumptionEvent.create_event!
                                            INSERT INTO consumption_events (… purchase_id …)
```

**Expected.** Once the purchase is refunded, the manifest route answers like the
download page and writes nothing.

**Actual.** The person gets the manifest with the media location. In the recording,
`#104 UrlRedirectsController#smil` runs with no permission frame, renders through
`#141 UrlRedirect#smil_xml_for_product_file`, the request ends `HTTP 200`, and then
`#168 ConsumptionEvent.create_event!` issues `#191 INSERT INTO consumption_events`
for the refunded purchase. The scanner flagged the same statement as
`update-in-get-request`. Rule R1.1.

**Done when.** The probe `refuses the streaming manifest for a refunded purchase`
passes with its `pending` marker removed, its recording shows a non-200 response and
no `INSERT INTO consumption_events`, and the download page recording still shows
`404`. `hls_playlist`, which is already behind `check_permissions`, keeps its
current recording.

**Next action.** `appmap-scan accept refunded-purchase-streaming-manifest-still-served` or
`appmap-scan dismiss refunded-purchase-streaming-manifest-still-served --reason "…"`.

### 🟢 Low

- **3** · The v2 API should refuse another seller's sale with an error status as the scope check does · [app/controllers/api/v2/sales_controller.rb](https://github.com/antiwork/gumroad/blob/e33840b5766aa2eb25857854436bb635ddc48d7a/app/controllers/api/v2/sales_controller.rb) `revoke_access`, [api/v2/base_controller.rb:44](https://github.com/antiwork/gumroad/blob/e33840b5766aa2eb25857854436bb635ddc48d7a/app/controllers/api/v2/base_controller.rb) `error_with_object` · On `PUT /api/v2/sales/:id/revoke_access` a token for another seller gets `HTTP 200` with `success: false` and no write, while the same route answers the wrong-scope refusal with `403`. A TODO at `base_controller.rb:44` records the 200 as the v2 contract. Rule R2.2. Fix, if wanted, is a 404 from `error_with_object` when the object is absent. Done when the other-seller probe recording shows a 4xx, or the team dismisses this as the documented contract. `appmap-scan accept api-v2-ownership-refusal-answers-200` or `dismiss`.

- **4** · The acceptance email job is enqueued inside the transaction that creates the membership · [app/controllers/settings/team/invitations_controller.rb:112](https://github.com/antiwork/gumroad/blob/e33840b5766aa2eb25857854436bb635ddc48d7a/app/controllers/settings/team/invitations_controller.rb) `accept`, and the sibling `create` at line 39 · In the recording `creates the membership when the invitee accepts`, `ActiveJob::Enqueuing#enqueue` (#761) runs after `INSERT INTO team_memberships` (#759) and before `RELEASE SAVEPOINT` (#763). `ActiveJob::Base.enqueue_after_transaction_commit` is `false` for `MailDeliveryJob` on this revision, so with the Sidekiq adapter the job is pushed while the row it reads is uncommitted. `create` has the same shape under `current_seller.with_lock` (#277 INSERT, #279 enqueue, #285 RELEASE). Rule R3.10. A person sees an acceptance email that is missing or wrong when the worker runs before commit, or after a rollback. Read with `get_call_tree`, `find_queries`, `find_calls`. Introduced in `d386b10a5` (2026-09-17). Done when the enqueue frame sits after the RELEASE SAVEPOINT frame. `appmap-scan accept team-invitation-accept-mail-enqueued-before-commit` or `dismiss`.

- **5** · The accepted and expired checks on the invitation run before the lock and are not repeated inside it · [app/controllers/settings/team/invitations_controller.rb:83](https://github.com/antiwork/gumroad/blob/e33840b5766aa2eb25857854436bb635ddc48d7a/app/controllers/settings/team/invitations_controller.rb) `accept` · The same recording shows `TeamInvitation#accepted?` at #647, the `SELECT users FOR UPDATE` at #671, and `update_as_accepted!` at #693 writing `UPDATE team_invitations` (#706) with no re-read of the invitation and no predicate on `accepted_at`. The locks cover the two users, not the invitation. Rule R3.2. A person who submits the acceptance twice sees the second request raise on the membership uniqueness validation instead of the "already accepted" message. Read with `get_call_tree`, `find_queries`. Introduced in `d386b10a5` (2026-09-17). Done when the recording shows the state check or a lock on `team_invitations` after the FOR UPDATE frame. `appmap-scan accept team-invitation-accepted-check-outside-lock` or `dismiss`.

## Coverage

```
Scan checkpoint · e33840b · pass 2 · component 11 of 11 reachable above the cut done (two factor)
  Coverage    29 of 29 ranked behaviors have a recording (100%) within the two budgets, 2 files not reached
  Pass 1      12 probes added · 10 pass · 2 fail (→ findings #1, #2) · 0 dropped (unstable)
  Pass 2      12 probes added · 12 pass · 11 in the baseline · 1 kept as evidence (no new coverage) · 0 dropped
  Findings    2 🔴 · 0 🟡 · 3 🟢 (#4, #5 from pass 2)
  Ignored     0 behaviors (scan-ignore.yml)
  Next        checkout/stripe_payment_presenter.rb (18, needs a live Stripe intent) · checkout/buyer_currency_eligibility.rb (18, no route)
  Remaining   2 files above the cut · budget left 0 probes
```

Pass 2 intents, written into `scan-backlog.yml` before any recording was opened:
compliance info update by the owner and refusal for a marketing member, API v2 user
show, update, and wrong-scope update, admin payout pause with and without a token, team
invitation by the owner, refusal for a marketing member, and acceptance by the invitee,
two factor login with a valid and with a wrong token. All 12 passed on this revision.
The no-token payout probe adds no coverage beyond the existing no-token suspend probe
(`discover` reported this), so it is kept under `evidence/` and not in the manifest. Its
recording is not imported by `appmap index` ("Too few parameter values were provided"), so
it was read from the test result and by hand, not through the MCP.

Pass 2 scanner run over 26 baseline and 3 evidence recordings: 45 hits, 24
`deprecated-crypto-algorithm` and 10 `unauthenticated-encryption` (same `ObfuscateIds`
noise as pass 1), 9 `update-in-get-request` (the known `stream.smil` write and
`GET /settings/team/accept/:id`, which is the invitation acceptance link and is meant to
write), 2 `n-plus-one-query` (`DashboardNav.earned_items` and
`UserComplianceInfoRequest.handle_new_user_compliance_info`, a bounded loop over the
compliance field list, not user facing). None became findings.

Pass 2 recordings read through the MCP with no mismatch against intent: compliance
replacement is `UPDATE user_compliance_info SET deleted_at` then `INSERT` inside one
savepoint, the marketing refusals exit through `Pundit::NotAuthorizedError`, the admin
payout pause runs `AdminApiToken.authenticate` and `record_used!` then the user update
and comment insert in one savepoint with an `admin_api_audit_logs` insert after, the
wrong-scope v2 update answers 403 with no write, and the wrong 2FA token reaches
`Devise.secure_compare` on the same path as the valid token and ends with a 303 back
to the challenge and no sign-in. Rate limiting for `/two-factor` is in
`config/initializers/rack_attack.rb`, middleware, so it is not a recorded frame (R1.21
read from the config, not the trace).

Top of `scan-backlog.yml` (`not_reached`), the next scan starts here:

- Stripe payment presenter, `Checkout::StripePaymentPresenter`, score 18, needs a live Stripe intent.
- Buyer currency eligibility, `Checkout::BuyerCurrencyEligibility`, score 18, pure function with no route of its own.

## Checks performed

| Check | Result | Note |
| --- | --- | --- |
| Components inventoried and scored | 6,508 files weighted · 1,825 scored · 24 at the top score of 18 · ✅ | `weights.json`, `score.json`, `score.md` in `files/` |
| Behaviors reached by a recording | 29 of 29 within the two budgets (100%) · ❌ 2 files to backlog · 0 ignored | Existing gold traces reach refund, closure, deletion, custom field, consumption analytics |
| Probes added and recorded | 24 added · 2 failed on this revision → #1, #2 · 22 pass | Failing recordings stable across two runs. Pass 2 stable across two runs for all 11 manifest entries |
| Scanner rules (`@appland/scanner` 1.91.3) | ⚠️ pass 1 23 hits → 1 to #2 · pass 2 45 hits → 0 new findings | `update-in-get-request` on `stream.smil` is #2. `deprecated-crypto-algorithm` and `unauthenticated-encryption` (AES-256-CBC in `ObfuscateIds` for public external ids) protect no secret, R1.23 does not apply. Pass 2 report in `files/scanner/report-pass2.json` |
| Recordings read against stated intent | ⚠️ 2 mismatches → #1, #2 · pass 2 0 mismatches | Read with `list_endpoints`, `list_labels`, `find_requests`, `find_calls`, `find_queries`, `find_exceptions`, `get_call_tree`. Pass 2 outputs in `files/mcp/pass2/` |
| Sibling paths compared | ⚠️ → #1, #2, #3, #4 | `GET /r/{id}` 404 against `stream.smil` 200 and `media_urls` 200. Ownership refusals: dashboard 404, mobile 404, v2 200. Invitation `create` and `accept` both enqueue inside the transaction |
| Database queries | ⚠️ → #2, #4, #5 | `INSERT INTO consumption_events` on a GET for a refunded purchase. Enqueue between `INSERT team_memberships` and `RELEASE SAVEPOINT`. `UPDATE team_invitations` without a state predicate after a pre-lock check |
| Transactions | ⚠️ → #4, #5 | Compliance replacement and admin payout pause are each one savepoint with the writes inside. Team invitation paths carry the job enqueue inside the savepoint |
| HTTP responses | ✅ clean | No 5xx. Refusals answer 401, 403 or 404 except #3. Wrong 2FA token answers 303 to the challenge |
| Exceptions | ✅ clean | `Pundit::NotAuthorizedError` on the discount, compliance and invitation refusals is rescued. `JSON::ParserError` rows come from the AppMap hook parsing non-JSON bodies, not the app |

<details>
<summary><b>Scan detail</b> · inventory, coverage, probes, labels</summary>

### Inventory

Files at the top score (18) grouped by component, in `score.md` order:

1. **checkout** `stripe_payment_presenter.rb`, `buyer_currency_eligibility.rb`, `discounts_controller.rb` (probed), `stripe_intent_status.rb`
2. **admin** `api/internal/admin/users_controller.rb` (probed), `api/internal/admin/payouts_controller.rb`
3. **auth and account** `users_controller.rb`, `update_user_compliance_info.rb`, `two_factor_authentication_controller.rb`
4. **content delivery** `url_redirects_controller.rb` (probed), `url_redirect_presenter.rb`
5. **API v2** `api/v2/sales_controller.rb` (probed), `api/v2/users_controller.rb`
6. **mobile API** `api/mobile/purchases_controller.rb` (probed)
7. **customer management** `customers_controller.rb`, `purchases_controller.rb` (probed)
8. **payouts and tax** `payouts_helper.rb`, `taxjar_api.rb`
9. **offer codes** `offer_code_discount_computing_service.rb`, `checkout/discounts_controller.rb` (probed)
10. **affiliates and team** `affiliated_products_presenter.rb`, `settings/team/invitations_controller.rb`

### Coverage Matrix

| Behavior | Reached by | Status |
| --- | --- | --- |
| A refunded purchase is refused on the download page | `refuses the file download page for a refunded purchase` | ✅ |
| **A refunded purchase is refused on the streaming manifest** | `refuses the streaming manifest for a refunded purchase` | ❌ fails → #2 |
| **A refunded purchase is refused on the media urls route** | `refuses the media urls for a refunded purchase` | ❌ fails → #1 |
| A seller token with edit_sales revokes its own sale | `revokes access to the seller's own sale with the edit_sales scope` | ✅ |
| Another seller's token cannot revoke the sale | `does not revoke access to another seller's sale` | ✅ no write, status → #3 |
| A view_sales token cannot revoke | `does not revoke access with a token that only carries view_sales` | ✅ 403 |
| The buyer archives a purchase in the mobile library | `lets the buyer archive a purchase in the mobile library` | ✅ |
| Another buyer cannot delete the purchase | `does not let another buyer delete the purchase from the mobile library` | ✅ 404 |
| Another seller cannot revoke from the dashboard | `does not let another seller revoke access to the sale` | ✅ 404 |
| A valid admin token suspends for fraud | `suspends a user for fraud with a valid admin token` | ✅ |
| No admin write without a token | `does not suspend a user without an admin token` | ✅ 401 |
| Another seller cannot edit a discount | `does not let another seller rename a discount` | ✅ 401 via Pundit |
| Refund moves the seller balance | gold trace `refunds a successful purchase and moves the seller balance` | ✅ |
| Account closure soft-deletes and frees the username | gold trace `account closure` | ✅ |
| Product deletion leaves the sibling alive | gold trace `product deletion` | ✅ |
| Post-purchase custom field is stored | gold trace `download page writes` | ✅ |
| Download page consumption event | gold trace `records a consumption event for the download page` | ✅ |
| The owner replaces compliance info with a new alive row | `replaces the owner's compliance info with a new alive row` | ✅ |
| A marketing member cannot update compliance info | `does not let a marketing team member update compliance info` | ✅ Pundit |
| A view_public token reads the resource owner | `shows the resource owner with a view_public token` | ✅ |
| An edit_profile token updates the owner's name | `updates the resource owner's name with an edit_profile token` | ✅ |
| A view_public token cannot update the owner | `does not update the resource owner with a view_public token` | ✅ 403 |
| A valid admin token pauses payouts and records the reason | `pauses payouts with a valid admin token and records the reason` | ✅ |
| No payout pause without a token | `does not pause payouts without an admin token` | ✅ 401, evidence only |
| The owner invites a new member | `lets the owner invite a new team member` | ✅ enqueue inside transaction → #4 |
| A marketing member cannot invite | `does not let a marketing team member invite` | ✅ Pundit |
| The invitee accepts and gets a membership | `creates the membership when the invitee accepts` | ✅ writes, shape → #4, #5 |
| A valid second factor completes login | `signs in after the password step with a valid token` | ✅ |
| A wrong second factor does not sign in | `does not sign in with a wrong token` | ✅ 303, no sign-in |

### Probes added

| Probe | Drives | Result on this revision | Recording |
| --- | --- | --- | --- |
| `content_delivery_probe_spec.rb` refuses the file download page | `GET /r/:id`, refunded | passes | `baseline/appmaps/rspec/Probe_content_delivery_after_refund_refuses_the_file_download_page_for_a_refunded_purchase.appmap.json` |
| `content_delivery_probe_spec.rb` refuses the streaming manifest | `GET /r/:id/:file/stream.smil`, refunded | **fails → #2** | `evidence/probe/Probe_content_delivery_after_refund_refuses_the_streaming_manifest_for_a_refunded_purchase/run1.appmap.json` |
| `content_delivery_probe_spec.rb` refuses the media urls | `GET /media_urls/:id`, refunded | **fails → #1** | `evidence/probe/Probe_content_delivery_after_refund_refuses_the_media_urls_for_a_refunded_purchase/run1.appmap.json` |
| `api_v2_sales_probe_spec.rb` (3) | `PUT /api/v2/sales/:id/revoke_access`, own, other seller, wrong scope | pass | `baseline/appmaps/rspec/Probe_API_v2_sale_access_revocation_*.appmap.json` |
| `mobile_and_seller_probe_spec.rb` (3) | `POST /mobile/purchases/:id/archive`, `DELETE /mobile/purchases/:id`, `PUT /purchases/:id/revoke_access` | pass | `baseline/appmaps/rspec/Probe_purchase_ownership_on_write_routes_*.appmap.json` |
| `admin_and_discount_probe_spec.rb` (3) | `POST /internal/admin/users/suspend_for_fraud` with and without token, `PUT /checkout/discounts/:id` | pass | `baseline/appmaps/rspec/Probe_admin_token_and_discount_ownership_*.appmap.json` |
| `compliance_and_team_probe_spec.rb` (5, pass 2) | `PUT /settings/payments` owner and marketing, `POST /settings/team/invitations` owner and marketing, `GET /settings/team/accept/:id` | pass, shape → #4, #5 | `baseline/appmaps/rspec/Probe_compliance_info_and_team_invitations_*.appmap.json` |
| `api_user_admin_payouts_2fa_probe_spec.rb` (7, pass 2) | `GET /api/v2/user`, `PUT /api/v2/user` two scopes, `POST /internal/admin/payouts/pause` with and without token, `POST /login` then `POST /two-factor` valid and wrong | pass | `baseline/appmaps/rspec/Probe_API_v2_user_admin_payouts_and_two-factor_login_*.appmap.json`, no-token payout under `evidence/probe/` |

### Suggested Labels

- **`security.authorization`** · [app/controllers/url_redirects_controller.rb:509](https://github.com/antiwork/gumroad/blob/e33840b5766aa2eb25857854436bb635ddc48d7a/app/controllers/url_redirects_controller.rb) `UrlRedirectsController#check_permissions` · the frame whose absence is findings 1 and 2. Private, so `appmap.yml` needs it listed explicitly to appear in recordings.
- **`security.authentication`** · [app/controllers/api/internal/admin/base_controller.rb](https://github.com/antiwork/gumroad/blob/e33840b5766aa2eb25857854436bb635ddc48d7a/app/controllers/api/internal/admin/base_controller.rb) `authorize_admin_token!` · the frame the no-token probe proves.
- **`security.authorization`** · `Pundit::Context#authorize` · the discount, compliance and invitation probes exit through it.
- **`security.authentication`** · `TwoFactorAuthentication#token_authenticated?` · the frame both 2FA probes reach, already visible because it is public.
- **`job.create`** · `ActiveJob::Enqueuing#enqueue` · would make finding 4 a scanner rule (enqueue between SAVEPOINT and RELEASE).

</details>

## How this scan was invoked

- **Request:** "Use the appmap-scan skill to scan main of this repository for latent defects: check every prerequisite first, weight the components, run one budgeted pass, and stop at the report to ask me accept/dismiss per finding."
- **Pass 2 request:** "keep going please add more scans"
- **Scan:** `appmap-scan e33840b --budget 12`, then a second `--budget 12` from the top of `not_reached`
- **Scanned:** `e33840b5766aa2eb25857854436bb635ddc48d7a` in worktree `cases/gumroad/repo` · **Probe commit:** `afb2b1c37`, pass 2 `bfd1932de` on `scan/e33840b` (local, not pushed)
- **Recordings:** `gold_traces/baseline/appmaps` (passing probes) and `gold_traces/evidence/probe/` (failing probes) at the probe commit, copied to `files/gold_traces/`
- **MCP:** `appmap query mcp --appmap-dir tmp/scan-input --query-db tmp/scan_query.db` driven by `files/mcp_read.mjs`, outputs in `files/mcp/`

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
