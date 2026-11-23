# gumroad gold trace examples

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
