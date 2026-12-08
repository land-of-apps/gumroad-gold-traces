# antiwork/gumroad

<!-- cover:start -->
## At a glance

A latent-defect scan of Gumroad at `e33840b` (one revision, no comparison): 2 high and 3 low findings, listed in [FINDINGS.md](FINDINGS.md). Both highs are one shape: after a refund, Gumroad closes the download page, but two sibling routes (`/media_urls` and the streaming manifest) never check the refund and keep handing out signed file links. **Access control, web requests, file I/O (signed S3 URLs).** Scan findings stay open until accepted or dismissed.

![What goes wrong](diagrams/issue-flow.svg)

## What the recordings show

Every call, query and exception below is from the AppMap recordings committed in this folder. The boxes quote the source line behind each step. Drawn with the `appmap-diagram` skill from getappmap/skills; the notes behind them are in [`diagrams/`](diagrams/), so they can be drawn again.

**Where the check runs:** the download page for a refunded purchase goes through `check_permissions` and answers 404.

![sequence-checked](diagrams/sequence-checked.png)

**Where it doesn't:** `/media_urls/<token>` for the same refunded purchase skips the check and signs a download URL for each file.

![sequence-unchecked](diagrams/sequence-unchecked.png)

## Reproduce it

```sh
./reproduce.sh            # rebuild both commits and compare the committed recordings
RECORD=1 ./reproduce.sh   # also re-run the tests and re-record
```

---
<!-- cover:end -->

Status: done (report written, findings open for accept or dismiss)
Date: 2026-09-24 to 2026-09-25
Scanned SHA: `e33840b5766aa2eb25857854436bb635ddc48d7a`

Latent defect scan of https://github.com/antiwork/gumroad at commit `e33840b`
(current main on 2026-09-24). Single revision, no comparison. Ruby on Rails, MySQL,
Redis, Elasticsearch, Sidekiq. Payments through Stripe, PayPal and Braintree.

Result: 2 high, 0 medium, 3 low. Both high findings are one shape: the refund check
that closes the download page is absent on two sibling content routes. The two pass 2
findings are both in team invitations (R3.10 and R3.2). Report in
[FINDINGS.md](FINDINGS.md).

## Ranking

Scored from the repository before it was run, then checked against the clone.

| Criterion | Score | From the repository |
| --- | --- | --- |
| Agent reach | 2 | Ruby agent records rspec, HTTP through rack-test, SQL through the MySQL adapter, and the Rails controller and job layers with the committed `appmap.yml`. |
| Density of decisions | 2 | Authorization (Pundit policies and Devise), persistence, payments, payouts and inbound webhooks sit on the same request paths. |
| Cost of a wrong shape | 2 | Money moves on checkout, refund and payout. Access to paid content is decided per request. |
| Test suite as coverage | 2 | 89 request spec files and 114 controller spec directories reach MySQL through factories. Feature specs run Capybara. |
| Runnable | 1 | Five containers from `docker/docker-compose-local.yml`: MySQL, Redis, Elasticsearch, MinIO, DynamoDB local. `db:seed` is required or purchase factories fail. |

Total 9. The clone agrees with the table.

## Subsystems and tiers

Placed by TIERS.md from `config/routes.rb` (1576 lines) and the directory names under
`app/services`, before any code inside was read. Density counts how many of
authorization, persistence, payments and external calls sit on the path: 0 none or
one that is only presentation, 1 for one, 2 for several. Cost is 0 cosmetic, 1 a user
sees wrong data, 2 money moves or data is lost or someone gets access they should not.

| Subsystem | Routes or services | Density | Cost | Tier |
| --- | --- | --- | --- | --- |
| Checkout and order creation | `orders`, `purchases#create`, `checkout/*`, `braintree`, `paypal`, `stripe/setup_intents`, `Order::*`, `Purchase::Create*`, `Charge::*` | 2 | 2 | 1 |
| Refunds | `purchases/:id/refund`, `refund_for_fraud`, `refund_taxes`, `Purchase::HandleFailedRefund`, `Purchase::PresentmentRefund` | 2 | 2 | 1 |
| Payouts and balance | `payouts`, `instant_payouts`, `scheduled_payouts`, `balance`, `PayoutUsersService`, `InstantPayoutsService`, `ForfeitBalanceService`, `UpdatePayoutMethod` | 2 | 2 | 1 |
| Payment processor webhooks | `stripe-webhook`, `stripe-connect-webhook`, `paypal-webhook`, `braintree` webhook, `foreign_webhooks` | 2 | 2 | 1 |
| Disputes and chargebacks | `purchases/:id/dispute_evidence`, `DisputeEvidence::*`, `EarlyFraudWarning` | 2 | 2 | 1 |
| Subscriptions lifecycle | `subscriptions/*`, `cancel_subscription`, `pause`, `resume`, `restart`, `magic_link`, `Subscription::Updater`, `Subscription::RestartAtCheckout` | 2 | 2 | 1 |
| Preorders and commissions release | `preorders`, `commissions/complete`, `calls` | 2 | 2 | 1 |
| Login, signup, two factor, passkeys, password reset | `login`, `signup`, `two-factor`, `passkeys`, `forgot_password`, `reset_password`, `magic_link`, `sessions` | 2 | 2 | 1 |
| OAuth applications and tokens | `oauth/applications`, `oauth/authorizations`, `oauth/token`, `oauth/device_*`, `authorized_applications`, `mobile_pre_authorization` | 2 | 2 | 1 |
| Public API v2 | `api/v2/*` under bearer scopes: `sales`, `payouts`, `licenses`, `links`, `subscribers`, `resource_subscriptions`, `tax_forms` | 2 | 2 | 1 |
| Mobile API | `api/mobile/*`: `sessions`, `purchases`, `devices`, `url_redirects`, `subscriptions`, `licenses` | 2 | 2 | 1 |
| Content delivery and download page | `r/:token`, `d/:token`, `url_redirects/*`, `streaming_urls`, `stream`, `media_locations`, `consumption_analytics`, `purchase_custom_fields`, `secure_url_redirect` | 2 | 2 | 1 |
| License keys | `licenses/verify`, `enable`, `disable`, `license-key-lookup`, `api/v2/licenses` | 2 | 2 | 1 |
| Seller customer management | `customers/*`, `revoke_access`, `undo_revoke_access`, `resend_receipt`, `mark_as_shipped`, `change_can_contact`, `Purchase::ReassignByEmail` | 2 | 2 | 1 |
| Account closure and GDPR erasure | `users/deactivate`, `GdprDataErasureService`, `GdprBuyerErasureService` | 2 | 2 | 1 |
| Team memberships and account switching | `team/*`, `invitations`, `switch_account`, `sellers/*`, `TeamInvitationThrottle` | 2 | 2 | 1 |
| Admin actions | `admin/*` and `api/internal/admin/*`: `suspend_for_fraud`, `suspend_for_tos_violation`, `refund_all_for_fraud`, `add_credit`, `block_buyer`, `mark_compliant`, `impersonate` | 2 | 2 | 1 |
| Affiliates and collaborators revenue share | `affiliates`, `affiliate_requests`, `global_affiliates`, `collaborators`, `Collaborator::*`, `AffiliateEarningsCache` | 2 | 2 | 1 |
| Offer codes and discounts | `offer_codes`, `checkout/discounts`, `compute_discount`, `BestOfferCodeService`, `OfferCodeDiscountComputingService`, `PurchasingPowerParityService` | 2 | 2 | 1 |
| Tax compliance and remittance | `tax_forms`, `compliance_info`, `beneficial_owners`, `TaxRemittances::*`, `*VatValidationService`, `UpdateUserComplianceInfo` | 2 | 2 | 1 |
| Third party integrations | `integrations/*`: `discord`, `zoom`, `circle`, `google_calendar`, `join_server`, `leave_server` | 2 | 2 | 1 |
| Product creation and editing | `links`, `products/*`, `variants`, `variant_categories`, `skus`, `files`, `covers`, `thumbnails`, `product_duplicates`, `SaveFilesService`, `ProductDuplicatorService` | 2 | 1 | 2 |
| Bundles and upsells | `bundles/*`, `upsells`, `SaveUpsellService`, `Bundle::*` | 2 | 1 | 2 |
| Posts, emails and workflows | `posts`, `installments`, `send_post`, `workflows`, `emails`, `SaveInstallmentService`, `Workflow::*`, `PostSendgridApi`, `PostResendApi` | 2 | 1 | 2 |
| Email provider webhooks and suppression | `sendgrid-webhook`, `resend-webhook`, `sns-webhook`, `HandleEmailEventInfo`, `EmailSuppressionManager` | 2 | 1 | 2 |
| Communities chat | `communities/*`, `chat_messages`, `last_read_chat_message` | 2 | 1 | 2 |
| Reviews and review videos | `product_reviews`, `product_review_responses`, `product_review_videos`, `reviews` | 2 | 1 | 2 |
| Custom domains and SSL | `custom_domain/*`, `acme_challenges`, `CustomDomainVerificationService`, `SslCertificates::*` | 2 | 1 | 2 |
| Settings and profile | `settings/main`, `settings/advanced`, `settings/billing`, `profile`, `profile_sections`, `social_connections`, `notification_settings` | 2 | 1 | 2 |
| Agent, Gumhead and AI features | `agent/*`, `gumhead`, `gumclaw`, `muse`, `ai_product_details_generations`, `Ai::*` | 2 | 1 | 2 |
| Audience, followers, imported customers | `followers`, `follow`, `imported_customers`, `audience`, `subscribe`, `unsubscribe` | 2 | 1 | 2 |
| Library and wishlists | `library`, `wishlists`, `save_to_library`, `add_purchase_to_library` | 1 | 1 | 3 |
| Exports | `payouts/exports`, `exportables`, `Exports::*` | 1 | 1 | 3 |
| Analytics and dashboard | `analytics`, `dashboard`, `data_by_date`, `by_state`, `by_referral`, `CreatorAnalytics::*`, `UtmLink*` | 1 | 1 | 3 |
| Discover and search | `discover`, `discover_search_autocomplete`, `recommended_products`, `tags`, `categories`, `ProductIndexingService` | 1 | 0 | 3 |
| Public pages, blog, help center | `pages`, `gumroad_blog`, `help_center`, `about`, `features`, `careers`, `robots`, `sitemap`, `llms` | 0 | 0 | 3 |
| Internal UI backing API | `api/internal/*` not under `admin` | 1 | 1 | 3 |
| Embeds and third party analytics | `js/*`, `embed`, `third_party_analytics`, `embedded_javascripts` | 1 | 0 | 3 |
| Health and operational | `healthcheck`, `test_pings`, `favicons`, `indexnow_keys` | 0 | 0 | 3 |

21 subsystems in tier 1, 10 in tier 2, 8 in tier 3.

## Prerequisite gate (appmap-scan)

All eight passed before any probe was written.

| Prerequisite | Result |
| --- | --- |
| One revision, no comparison | yes, `e33840b` |
| AppMap CLI 3.204.0 or later | 3.204.0, installed from npm with `npm install -g @appland/appmap` |
| Scanner runnable | `@appland/scanner` 1.91.3 via npx |
| `appmap.yml` | present, in `files/appmap.yml` |
| `gold_traces/manifest.yaml` | present, 5 stable entries before the scan |
| Docker or Podman | Docker, five containers from `docker/docker-compose-local.yml` |
| Full git history | `git fetch --unshallow`, 4,452 commits |
| Clean working tree | clean at `e33840b` before `scan/e33840b` was created |

## Weights and score

`files/make_weights.mjs` assigns a weight to every file by path: 3 for money, access,
credentials and admin paths, 2 for data integrity, 1 for the rest of the application
Ruby, 0 for generated, vendor, public and test files. 6,508 files weighted, 4,683
dropped at 0. `score.mjs` then ranks by `weight x (test_gap + observability_gap +
churn)`. Output in `files/weights.json`, `files/score.json`, `files/score.md`. 24 files
share the top score of 18. The first budget of 12 probes reached six components among
them: content delivery, API v2, mobile API, customer management, admin, offer codes. A
second budget of 12 probes reached the next five: compliance info, API v2 users,
internal admin payouts, team invitations, two factor login. The two files not reached
(Stripe payment presenter, buyer currency eligibility) are listed in
`files/gold_traces/scan-backlog.yml` under `not_reached`.

The mechanical tier table above and the score agree on tier 1. The score adds a
finer order inside tier 1 that the tier rule does not give.

## Recording setup

Ruby 3.4.3 and Node 22.23.2 through mise. `gem "appmap"` added to the test group
(`files/Gemfile.diff`). Recording command:

```
APPMAP=true APPMAP_DISPLAY_PARAMS=true APPMAP_RECORD_REQUESTS=false DISABLE_SPRING=1 bin/rspec <spec>
```

`appmap.yml` excludes `String#unpack`, Logger, ActiveSupport callback sequences, cookie
and session jar reads, `Feature.active?` and Flipper. Baselines are managed with
`appmap-gold-traces/assets/manage.mjs` (`check --record`, `update`). Recordings are
sanitized with `appmap sanitize`. The sanitizer skips array-valued `set-cookie`
headers (getappmap/appmap-js issue 2404), so those were tokenized by hand in all 24
recordings that carried them, `_gumroad_guid`, `XSRF-TOKEN` and
`_gumroad_app_session_test` values replaced with `<cookieN>`. The call trees under
`files/mcp/` were regenerated from the committed sanitized recordings (index rebuilt
over `files/gold_traces/`), so they hold only the placeholder values the recordings
hold.

Tool limits met, none patched:

- Rails private methods are not in the recordings, so `before_action` callbacks
  such as `UrlRedirectsController#check_permissions` do not appear as frames. Their
  presence is read from the HTTP status and the calls that follow. Listing them in
  `appmap.yml` would fix this and is suggested in FINDINGS.md.
- The license key lookup gold trace was nondeterministic (database generated ids in
  SQL differed across runs) and was removed from the baseline. Marked not reached.
- `get_call_tree` clips large recordings. The download page recording (2,629 events)
  was read with `find_requests` and `find_calls` instead.
- The MCP server was driven from a script (`files/mcp_read.mjs`) speaking JSON-RPC
  over stdio, because no MCP client was wired into this session. Every tool call and
  its output is in `files/mcp/`. No recording JSON was opened by hand except for the
  cookie tokenization above.

## Coverage

5 gold traces existed: refund, account closure, product deletion, post-purchase
custom field, download page consumption event. Pass 1 added 12 probes in
`spec/gold_traces/*_probe_spec.rb`, positive and negative, written as intent
statements in `scan-backlog.yml` before their recordings were opened. 10 pass and are
seeded as baselines. 2 fail their intent assertion with stable recordings, kept under
RSpec `pending` and stored in `files/gold_traces/evidence/probe/`. Pass 2 added 12
more in `compliance_and_team_probe_spec.rb` and
`api_user_admin_payouts_2fa_probe_spec.rb`. All 12 pass, 11 are seeded as baselines
(26 baselines now), 1 is kept as evidence because `discover` reported no new coverage.
0 dropped as unstable in either pass.

| Tier 1 subsystem | Coverage pass 1 | Coverage pass 2 |
| --- | --- | --- |
| Content delivery and download page | 3 probes + 2 gold traces | |
| Public API v2 | 3 probes | 3 probes (user show, update, wrong scope) |
| Mobile API | 2 probes | |
| Seller customer management | 1 probe | |
| Admin actions | 2 probes | 2 probes (payout pause with and without token) |
| Offer codes and discounts | 1 probe | |
| Refunds | 1 gold trace | |
| Account closure and GDPR erasure | 1 gold trace | |
| Tax compliance and remittance | | 2 probes (owner update, marketing refused) |
| Team memberships and account switching | | 3 probes (owner invites, marketing refused, invitee accepts) |
| Login, signup, two factor, passkeys, password reset | | 2 probes (valid token, wrong token) |
| Checkout with a live Stripe intent, payout execution, processor webhooks, disputes, subscriptions, preorders, OAuth issuance, license keys, affiliates, tax, integrations | not reached, budget | not reached, budget |

## Outcomes

One line per tier 1 subsystem.

- Content delivery and download page: 2 findings, R1.1, `smil` and `media_urls` serve a refunded purchase that the download page refuses.
- Public API v2: 1 low finding, ownership refusal answers 200 where the scope refusal answers 403, documented as the v2 contract in a TODO.
- Mobile API: clean, wrong buyer gets 404 before any write.
- Seller customer management: clean, wrong seller gets 404 before any write.
- Admin actions: clean, missing token gets 401 before any write.
- Offer codes and discounts: clean, wrong seller is refused by Pundit before any write.
- Refunds: clean on the existing gold trace.
- Account closure and GDPR erasure: clean on the existing gold trace.
- Tax compliance and remittance: clean, the owner update replaces the row inside one savepoint, the marketing member is refused by Pundit before any write, the admin pause writes the user, the reason and the audit row with a valid token and nothing without one.
- Team memberships and account switching: 2 low findings, R3.10 the invitation mail job is enqueued inside the transaction on both `create` and `accept`, R3.2 the accepted check runs before the lock and is not repeated inside it.
- Login, signup, two factor, passkeys, password reset: clean, the wrong token reaches the same `secure_compare` frame as the valid one and ends in a 303 back to the challenge with no sign-in. Rate limiting is Rack::Attack middleware and was read from the config, not the trace.
- Checkout with a live Stripe intent, payout execution, processor webhooks, disputes, subscriptions, preorders, OAuth issuance, license keys, affiliates, tax, integrations: not reached.

Scanner pass 1: 23 unique rule hits. One (`update-in-get-request` on `stream.smil`) is
finding 2. The crypto hits are AES-256-CBC in `ObfuscateIds` for public external ids
and protect no secret. Scanner pass 2: 45 hits, none new as findings. The
`update-in-get-request` on `GET /settings/team/accept/:id` is the invitation link and is
meant to write. The two `n-plus-one-query` hits are a bounded loop over the compliance
field list and the dashboard nav.

Tool limits: the no-token payout evidence recording is not imported by `appmap index`
("Too few parameter values were provided") and was read by hand. `get_call_tree` needs
the indexed file path, not the recording name.

## Scoring lines

For SCORING.md, copied by whoever merges:

| Application | SHA | Date | Tier 1 subsystems | Recorded | Findings | Probes | Notes |
| --- | --- | --- | --- | --- | --- | --- | --- |
| antiwork/gumroad | `e33840b` | 2026-09-25 | 21 | 11 | 2 high, 0 medium, 3 low | 24 added, 22 pass, 2 fail | two budgets of 12, appmap-scan |

## Ranking

No correction to the five criteria. Total stays 9. Status: done.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
