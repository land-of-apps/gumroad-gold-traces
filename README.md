# gumroad gold trace examples

<!-- cover:start -->
## The issues in this repository

Each issue has its own folder with its own README and `reproduce.sh`. Pick one, open its folder, and follow "Reproduce it". The pictures are drawn from the recordings in that folder.

### [Gumroad: a closed account, and the Gumroad account's team members, keep the staff flag](controls/gumroad-closed-account-keeps-staff-flag/)

Closing an account left its staff flag set, and closing the Gumroad company account left the flag set on all its team members: they could still open the admin area and impersonate users. PR 7784 clears the flags on closure. **Access control (staff privileges), web requests, SQL.** Control: found blind on BASE; HEAD is the fix. The admin API token it missed is a separate novel case.

[![What goes wrong](controls/gumroad-closed-account-keeps-staff-flag/diagrams/issue-flow.svg)](controls/gumroad-closed-account-keeps-staff-flag/)

<details><summary>Show the before and after traces</summary>

**Before the fix** (BASE `efc357177`): after closure, the team member's impersonation request still runs the admin action.

![sequence-base](controls/gumroad-closed-account-keeps-staff-flag/diagrams/sequence-base.png)

**After the fix** (HEAD `c8daccf9d`, PR 7784): `clear_team_member_flags!` runs inside closure, and the later impersonation request no longer reaches the admin action.

![sequence-head](controls/gumroad-closed-account-keeps-staff-flag/diagrams/sequence-head.png)

</details>

Reproduce: [controls/gumroad-closed-account-keeps-staff-flag/](controls/gumroad-closed-account-keeps-staff-flag/) (see its README).

### [Gumroad: one invalid owned record blocks account closure forever](controls/gumroad-closure-blocked-by-invalid-owned-record/)

A seller whose profile section held a value the current schema refuses could never close their account: every attempt failed on the same row and nothing was deleted. PR 7889 lets closure skip validations on owned records. **Resiliency, data lifecycle, SQL, web requests.** Control: found blind on BASE; HEAD is the fix. The same probe found two novel neighbours (product creation and OAuth tokens).

[![What goes wrong](controls/gumroad-closure-blocked-by-invalid-owned-record/diagrams/issue-flow.svg)](controls/gumroad-closure-blocked-by-invalid-owned-record/)

<details><summary>Show the before and after traces</summary>

**Before the fix** (BASE `63561f5c4`): a product delete inside closure raises `RecordInvalid` and the closure fails.

![sequence-base](controls/gumroad-closure-blocked-by-invalid-owned-record/diagrams/sequence-base.png)

**After the fix** (HEAD `eb57d3de6`): closure completes, owned records are soft-deleted and the public pages answer 404.

![sequence-head](controls/gumroad-closure-blocked-by-invalid-owned-record/diagrams/sequence-head.png)

</details>

Reproduce: [controls/gumroad-closure-blocked-by-invalid-owned-record/](controls/gumroad-closure-blocked-by-invalid-owned-record/) (see its README).

### [antiwork/gumroad](gold-trace-scan/gumroad/)

A latent-defect scan of Gumroad at `e33840b` (one revision, no comparison): 2 high and 3 low findings, listed in [FINDINGS.md](FINDINGS.md). Both highs are one shape: after a refund, Gumroad closes the download page, but two sibling routes (`/media_urls` and the streaming manifest) never check the refund and keep handing out signed file links. **Access control, web requests, file I/O (signed S3 URLs).** Scan findings stay open until accepted or dismissed.

[![What goes wrong](gold-trace-scan/gumroad/diagrams/issue-flow.svg)](gold-trace-scan/gumroad/)

<details><summary>Show the before and after traces</summary>

**Where the check runs:** the download page for a refunded purchase goes through `check_permissions` and answers 404.

![sequence-checked](gold-trace-scan/gumroad/diagrams/sequence-checked.png)

**Where it doesn't:** `/media_urls/<token>` for the same refunded purchase skips the check and signs a download URL for each file.

![sequence-unchecked](gold-trace-scan/gumroad/diagrams/sequence-unchecked.png)

</details>

Reproduce: [gold-trace-scan/gumroad/](gold-trace-scan/gumroad/) (see its README).

### [Gumroad: an internal admin API token keeps working after its holder closes their account](gumroad-admin-api-token-outlives-closed-account/)

A staff member's internal admin API token keeps answering after they close their account, including looking up other users by email, until someone revokes it by hand. PR 7784 cleared the staff flag on closure but does not reach this token. **Access control, credentials, web requests, SQL.** Novel, low; latent on both commits.

[![What goes wrong](gumroad-admin-api-token-outlives-closed-account/diagrams/issue-flow.svg)](gumroad-admin-api-token-outlives-closed-account/)

<details><summary>Show the before and after traces</summary>

**Before** (BASE `efc357177`): the account is closed, then the same admin token still authenticates for `whoami` and `users/info`.

![sequence-base](gumroad-admin-api-token-outlives-closed-account/diagrams/sequence-base.png)

**After** (HEAD `c8daccf9d`, PR 7784): closure now also clears the staff flag, but the token still authenticates. Same result.

![sequence-head](gumroad-admin-api-token-outlives-closed-account/diagrams/sequence-head.png)

</details>

Reproduce: [gumroad-admin-api-token-outlives-closed-account/](gumroad-admin-api-token-outlives-closed-account/) (see its README).

### [Gumroad: re-submitting a pending email through the admin API still kills the confirmation link the user holds](gumroad-admin-email-resave-kills-confirmation-link/)

PR 8176 stopped Settings from killing a pending email's confirmation link when the same address is re-saved. The internal admin API has the same path and was not fixed: re-submitting the same pending address mints a new token and mails again, so the link the user holds stops working. **Credentials (confirmation tokens), web requests, SQL.** Novel, latent; chain complete with a local fix and its trace.

[![What goes wrong](gumroad-admin-email-resave-kills-confirmation-link/diagrams/issue-flow.svg)](gumroad-admin-email-resave-kills-confirmation-link/)

<details><summary>Show the before and after traces</summary>

**With the bug** (HEAD `9c751b19a`, after PR 8176): the admin re-submit rotates the token, and the mailed link finds no user.

![sequence-head](gumroad-admin-email-resave-kills-confirmation-link/diagrams/sequence-head.png)

**With the fix** (local branch): the same re-submit keeps the token, and the mailed link confirms the address.

![sequence-fix](gumroad-admin-email-resave-kills-confirmation-link/diagrams/sequence-fix.png)

</details>

Reproduce: [gumroad-admin-email-resave-kills-confirmation-link/](gumroad-admin-email-resave-kills-confirmation-link/) (see its README).

### [Gumroad: the admin purchase search answers 500 for a creator filter combined with an amount or a date](gumroad-admin-purchase-search-creator-filter-500/)

Gumroad's admin purchase search failed with a 500 whenever a creator filter was combined with an amount or a date: the query joins `links`, which also has `price_cents` and `created_at`, so the unqualified column names were ambiguous. PR 7880 qualified them. **SQL, web requests, resiliency.** Control: the review found it blind on BASE; HEAD is the fix.

[![What goes wrong](gumroad-admin-purchase-search-creator-filter-500/diagrams/issue-flow.svg)](gumroad-admin-purchase-search-creator-filter-500/)

<details><summary>Show the before and after traces</summary>

**Before the fix** (BASE `f7da3e720`): the search query raises `StatementInvalid` on the ambiguous column.

![sequence-base](gumroad-admin-purchase-search-creator-filter-500/diagrams/sequence-base.png)

**After the fix** (HEAD `33d51bbde`, PR 7880): the columns are qualified as `purchases.price_cents`, and the purchase is returned.

![sequence-head](gumroad-admin-purchase-search-creator-filter-500/diagrams/sequence-head.png)

</details>

Reproduce: [gumroad-admin-purchase-search-creator-filter-500/](gumroad-admin-purchase-search-creator-filter-500/) (see its README).

### [Gumroad: once a live product reuses a deleted product's URL, the public API answers for the deleted product](gumroad-api-reused-url-answers-for-deleted-product/)

PR 8162 let a live product reuse a deleted product's URL. The public API still looks the slug up among all products, deleted ones included, so `GET` and `PUT /api/v2/products/<slug>` act on the deleted product: a rename returns success and changes nothing the seller can see. **Web requests, SQL, data integrity.** Novel, introduced by HEAD; chain complete with a local fix.

[![What goes wrong](gumroad-api-reused-url-answers-for-deleted-product/diagrams/issue-flow.svg)](gumroad-api-reused-url-answers-for-deleted-product/)

<details><summary>Show the before and after traces</summary>

**With the bug** (HEAD `9d933df8b`, PR 8162): the slug resolves to the deleted product and the rename is written to it.

![sequence-head](gumroad-api-reused-url-answers-for-deleted-product/diagrams/sequence-head.png)

**With the fix** (local branch): the lookup excludes deleted products and matches the custom permalink, so the live product is renamed.

![sequence-fix](gumroad-api-reused-url-answers-for-deleted-product/diagrams/sequence-fix.png)

</details>

Reproduce: [gumroad-api-reused-url-answers-for-deleted-product/](gumroad-api-reused-url-answers-for-deleted-product/) (see its README).

### [Gumroad: a collaborator's product editor lists the owner's files from every other product](gumroad-collaborator-file-picker-shows-owner-other-products/)

A collaborator invited to one product, opening its editor, was sent the owner's files from every other product: names and download URLs of files they had no access to. PR 7780 scoped the list to the edited product. **Access control, data exposure, SQL, web requests.** Control: found blind on BASE; HEAD is the fix.

[![What goes wrong](gumroad-collaborator-file-picker-shows-owner-other-products/diagrams/issue-flow.svg)](gumroad-collaborator-file-picker-shows-owner-other-products/)

<details><summary>Show the before and after traces</summary>

**Before the fix** (BASE `7035b28e6`): the editor's file list is the owner's whole library.

![sequence-base](gumroad-collaborator-file-picker-shows-owner-other-products/diagrams/sequence-base.png)

**After the fix** (HEAD `40b085c16`, PR 7780): `collaborator_editing?` adds `WHERE link_id = ?`, so only the edited product's file is listed.

![sequence-head](gumroad-collaborator-file-picker-shows-owner-other-products/diagrams/sequence-head.png)

</details>

Reproduce: [gumroad-collaborator-file-picker-shows-owner-other-products/](gumroad-collaborator-file-picker-shows-owner-other-products/) (see its README).

### [Gumroad: anyone can write download events against another buyer's purchase, and they land in the dispute evidence](gumroad-consumption-event-written-to-any-purchase/)

Anyone who knows a purchase's id (it appears in receipt and download links) can post fake download events against it, anonymously. Those events are later sent to Stripe as the buyer's access history when the buyer disputes the charge. PR 7928 protected the neighbouring endpoint and left this one. **Access control, web requests, SQL, payments evidence.** Novel, latent on both commits.

[![What goes wrong](gumroad-consumption-event-written-to-any-purchase/diagrams/issue-flow.svg)](gumroad-consumption-event-written-to-any-purchase/)

<details><summary>Show the before and after traces</summary>

**Before** (BASE `01223f018`): an anonymous post writes events against another buyer's purchase, and they reach the dispute evidence.

![sequence-base](gumroad-consumption-event-written-to-any-purchase/diagrams/sequence-base.png)

**After** (HEAD `e10f290ca`, PR 7928): unchanged. The PR protected `/purchase_custom_fields`, not this endpoint.

![sequence-head](gumroad-consumption-event-written-to-any-purchase/diagrams/sequence-head.png)

</details>

Reproduce: [gumroad-consumption-event-written-to-any-purchase/](gumroad-consumption-event-written-to-any-purchase/) (see its README).

### [Gumroad: a stale profile section stops the seller creating any product](gumroad-invalid-profile-section-blocks-product-create/)

A seller whose products section holds a sort value the current schema refuses cannot create any product: the API answers success: false and the UI bounces back to the form. PRs 7889 and 7892 fixed the delete side of this and left the create side. **Resiliency, SQL, web requests.** Novel, latent on both commits.

[![What goes wrong](gumroad-invalid-profile-section-blocks-product-create/diagrams/issue-flow.svg)](gumroad-invalid-profile-section-blocks-product-create/)

<details><summary>Show the before and after traces</summary>

**Before** (BASE `63561f5c4`): the insert succeeds, the section save fails validation, and the create rolls back.

![sequence-base](gumroad-invalid-profile-section-blocks-product-create/diagrams/sequence-base.png)

**After** (HEAD `eb57d3de6`): identical. The PRs fixed deletion only.

![sequence-head](gumroad-invalid-profile-section-blocks-product-create/diagrams/sequence-head.png)

</details>

Reproduce: [gumroad-invalid-profile-section-blocks-product-create/](gumroad-invalid-profile-section-blocks-product-create/) (see its README).

### [Gumroad: the marketing API lets a broad `account` token post to the seller's X account](gumroad-marketing-api-accepts-broad-account-token/)

An OAuth app holding only Gumroad's broad legacy `account` scope could read a product's marketing recommendations, approve the drafted copy and post it to the seller's X account. PR 7749 requires the specific marketing scope. **Access control (OAuth scopes), web requests, outbound posting.** Control: found blind on BASE; HEAD is the fix.

[![What goes wrong](gumroad-marketing-api-accepts-broad-account-token/diagrams/issue-flow.svg)](gumroad-marketing-api-accepts-broad-account-token/)

<details><summary>Show the before and after traces</summary>

**Before the fix** (BASE `2907bb9f4`): the account-only token passes `doorkeeper_authorize!`; the copy is approved and the tweet is posted.

![sequence-base](gumroad-marketing-api-accepts-broad-account-token/diagrams/sequence-base.png)

**After the fix** (HEAD `465a43051`, PR 7749): `doorkeeper_authorize!` requires the marketing scope; both requests are refused with 403.

![sequence-head](gumroad-marketing-api-accepts-broad-account-token/diagrams/sequence-head.png)

</details>

Reproduce: [gumroad-marketing-api-accepts-broad-account-token/](gumroad-marketing-api-accepts-broad-account-token/) (see its README).

### [Gumroad: the OAuth failure route still turns any link into a site notice or a blank popup page](gumroad-oauth-failure-route-echoes-any-notice/)

Anyone can craft a Gumroad link to `/users/auth/failure?error_description=<any text>` that lands a visitor on the payments settings page showing that text as Gumroad's own notice, or a link that answers a blank self-closing popup. PR 8157 fixed a 500 on this route but its guard sits after the branches that do this. **Web requests, content injection (phishing aid).** Novel, latent on both commits; chain complete with a local fix.

[![What goes wrong](gumroad-oauth-failure-route-echoes-any-notice/diagrams/issue-flow.svg)](gumroad-oauth-failure-route-echoes-any-notice/)

<details><summary>Show the before and after traces</summary>

**With the bug** (HEAD `34b2b79e4`, PR 8157): the request goes to the payments branch and redirects with the caller's text as the notice.

![sequence-head](gumroad-oauth-failure-route-echoes-any-notice/diagrams/sequence-head.png)

**With the fix** (local branch): a request without a strategy is sent to login, and the text is not shown.

![sequence-fix](gumroad-oauth-failure-route-echoes-any-notice/diagrams/sequence-fix.png)

</details>

Reproduce: [gumroad-oauth-failure-route-echoes-any-notice/](gumroad-oauth-failure-route-echoes-any-notice/) (see its README).

### [Gumroad: a third-party OAuth token keeps working after the seller closes the account](gumroad-oauth-token-outlives-closed-account/)

After a seller closes their Gumroad account, access tokens they gave third-party apps keep working: the closed account's name, email, products and sales stay readable through the public API. Closure revokes only the mobile app's tokens. **Access control, credentials, web requests, SQL.** Novel, latent on both commits.

[![What goes wrong](gumroad-oauth-token-outlives-closed-account/diagrams/issue-flow.svg)](gumroad-oauth-token-outlives-closed-account/)

<details><summary>Show the before and after traces</summary>

**Before** (BASE `63561f5c4`): after closure, the app's old token still authenticates.

![sequence-base](gumroad-oauth-token-outlives-closed-account/diagrams/sequence-base.png)

**After** (HEAD `eb57d3de6`, PRs 7889 and 7892): unchanged. Closure now completes for more sellers, and their tokens still work afterwards.

![sequence-head](gumroad-oauth-token-outlives-closed-account/diagrams/sequence-head.png)

</details>

Reproduce: [gumroad-oauth-token-outlives-closed-account/](gumroad-oauth-token-outlives-closed-account/) (see its README).

### [Gumroad: one bad section id in the product editor's request wipes the product's profile sections](gumroad-product-editor-sections-wipe/)

The product editor's section route never checks the section ids it is sent. One id that does not decode (or another seller's id) is stored in the product, and every section the product actually had is hard-deleted, with a 204. PR 8192 added these checks to the new API route only. **Data integrity, SQL, web requests.** Novel, latent on both commits; chain complete with a local fix.

[![What goes wrong](gumroad-product-editor-sections-wipe/diagrams/issue-flow.svg)](gumroad-product-editor-sections-wipe/)

<details><summary>Show the before and after traces</summary>

**With the bug** (HEAD `195a7a961`, PR 8192): the bad id is stored as `null` and both of the product's sections are deleted. 204.

![sequence-head](gumroad-product-editor-sections-wipe/diagrams/sequence-head.png)

**With the fix** (local branch): the id that does not decode is refused with 422 before anything is written.

![sequence-fix](gumroad-product-editor-sections-wipe/diagrams/sequence-fix.png)

</details>

Reproduce: [gumroad-product-editor-sections-wipe/](gumroad-product-editor-sections-wipe/) (see its README).

### [Gumroad: refunding a purchase that was never marked successful sends the Stripe refund, then rolls back the record of it](gumroad-refund-of-unmarked-purchase-rolls-back-after-stripe-refund/)

Refunding a purchase that was charged but never marked successful sent the refund to Stripe, then crashed looking up the seller's balance (`to_date` on nil). The database rolled back the refund record and the balance debit, so the money left on Stripe while Gumroad recorded nothing. PR 7861 fixed it. **Payments, resiliency, SQL, outside service (Stripe).** Control: found blind on BASE; HEAD is the fix.

[![What goes wrong](gumroad-refund-of-unmarked-purchase-rolls-back-after-stripe-refund/diagrams/issue-flow.svg)](gumroad-refund-of-unmarked-purchase-rolls-back-after-stripe-refund/)

<details><summary>Show the before and after traces</summary>

**Before the fix** (BASE `7ec34b44b`): Stripe refunds, then the balance lookup raises and everything Gumroad wrote is rolled back.

![sequence-base](gumroad-refund-of-unmarked-purchase-rolls-back-after-stripe-refund/diagrams/sequence-base.png)

**After the fix** (HEAD `b3a957a66`, PR 7861): the seller's balance is found and debited, and the refund is kept.

![sequence-head](gumroad-refund-of-unmarked-purchase-rolls-back-after-stripe-refund/diagrams/sequence-head.png)

</details>

Reproduce: [gumroad-refund-of-unmarked-purchase-rolls-back-after-stripe-refund/](gumroad-refund-of-unmarked-purchase-rolls-back-after-stripe-refund/) (see its README).

### [Gumroad: a team invitation mails the seller's own display name, as subject and body, to any address the seller types in](gumroad-team-invitation-mail-carries-seller-text-to-strangers/)

Any account, even one never reviewed and with no products, could type a stranger's address into the team-invitation form and Gumroad would email them from noreply@gumroad.com with the seller's own display name as the subject and body. With the name set to a fake charge notice and a phone number, that is a phishing mail sent by Gumroad. PR 7760 fixed it. **Outbound email, content injection, rate limits.** Control: found blind on BASE; HEAD is the fix.

[![What goes wrong](gumroad-team-invitation-mail-carries-seller-text-to-strangers/diagrams/issue-flow.svg)](gumroad-team-invitation-mail-carries-seller-text-to-strangers/)

<details><summary>Show the before and after traces</summary>

**Before the fix** (BASE `c9cc62fbf`): the invitation is sent with the seller-written name as subject.

![sequence-base](gumroad-team-invitation-mail-carries-seller-text-to-strangers/diagrams/sequence-base.png)

**After the fix** (HEAD `047adeb83`, PR 7760): the throttle now checks whether the sender is trusted and caps unreviewed sellers, and the mail no longer carries the display name.

![sequence-head](gumroad-team-invitation-mail-carries-seller-text-to-strangers/diagrams/sequence-head.png)

</details>

Reproduce: [gumroad-team-invitation-mail-carries-seller-text-to-strangers/](gumroad-team-invitation-mail-carries-seller-text-to-strangers/) (see its README).
<!-- cover:end -->

AppMap gold trace review cases for gumroad: each case folder holds the setup files Devin wrote (appmap.yml, the gold trace manifest, focused tests, setup scripts), the recordings, the review, and a `reproduce.sh` that rebuilds it.

How every case is built is in [PROTOCOL.md](PROTOCOL.md). Folder layout is the same as the original `evlawler/goldtrace-examples` repository, so relative paths in the scripts still work.

## Cases

- [`gold-trace-scan/gumroad`](gold-trace-scan/gumroad) — from `main`
- [`gumroad-admin-api-token-outlives-closed-account`](gumroad-admin-api-token-outlives-closed-account) — from `main`
- [`gumroad-admin-email-resave-kills-confirmation-link`](gumroad-admin-email-resave-kills-confirmation-link) — from `devin/1791317854-gumroad-8176-admin-email-token`
- [`gumroad-admin-purchase-search-creator-filter-500`](gumroad-admin-purchase-search-creator-filter-500) — from `devin/1790125446-gumroad-7880`
- [`gumroad-api-reused-url-answers-for-deleted-product`](gumroad-api-reused-url-answers-for-deleted-product) — from `devin/1791315310-gumroad-8162-api-reused-url`
- [`controls/gumroad-closed-account-keeps-staff-flag`](controls/gumroad-closed-account-keeps-staff-flag) — from `main`
- [`controls/gumroad-closure-blocked-by-invalid-owned-record`](controls/gumroad-closure-blocked-by-invalid-owned-record) — from `main`
- [`gumroad-collaborator-file-picker-shows-owner-other-products`](gumroad-collaborator-file-picker-shows-owner-other-products) — from `devin/1790121863-gumroad-7780`
- [`gumroad-consumption-event-written-to-any-purchase`](gumroad-consumption-event-written-to-any-purchase) — from `main`
- [`gumroad-invalid-profile-section-blocks-product-create`](gumroad-invalid-profile-section-blocks-product-create) — from `main`
- [`gumroad-marketing-api-accepts-broad-account-token`](gumroad-marketing-api-accepts-broad-account-token) — from `devin/1790123409-gumroad-7749`
- [`gumroad-oauth-failure-route-echoes-any-notice`](gumroad-oauth-failure-route-echoes-any-notice) — from `devin/1791318818-gumroad-8157-oauth-failure-notice`
- [`gumroad-oauth-token-outlives-closed-account`](gumroad-oauth-token-outlives-closed-account) — from `main`
- [`gumroad-product-editor-sections-wipe`](gumroad-product-editor-sections-wipe) — from `devin/1791313923-gumroad-8192-sections-wipe`
- [`gumroad-refund-of-unmarked-purchase-rolls-back-after-stripe-refund`](gumroad-refund-of-unmarked-purchase-rolls-back-after-stripe-refund) — from `devin/1790118805-gumroad-7861`
- [`gumroad-team-invitation-mail-carries-seller-text-to-strangers`](gumroad-team-invitation-mail-carries-seller-text-to-strangers) — from `devin/1790120648-gumroad-7760`

Copied from `evlawler/goldtrace-examples` on 2026-11-23. That repository is unchanged and still holds the full history and Devin's original branches.
