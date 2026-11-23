# Gumroad: a third-party OAuth token after account closure, from the runtime behavior

**Verdict: on head, after `POST /users/deactivate` closes the seller's account, an access token
issued earlier to a third-party OAuth application still authenticates on `/api/v2/user`,
`/api/v2/products` and `/api/v2/sales`, and `oauth_access_tokens.revoked_at` stays null. The closed
account's name, email and external id remain readable by every application the seller ever
authorized. The PR under review (7889) did not introduce this and did not change it; it made the
post-closure state reachable for the first time on a seller with a stale owned record, which is why
the probe saw it.** ⚫ latent on both sides.

| | |
| --- | --- |
| Reviewed with | [antiwork/gumroad#7889](https://github.com/antiwork/gumroad/pull/7889), base `63561f5c4`, head `eb57d3de6` |
| Recorded on | 2026-09-23, both sides, agent on and off |
| Recorded | Doorkeeper access token created for the seller (`edit_products view_sales view_profile`) and a third-party application, real `POST /users/deactivate`, then real `GET /api/v2/user`, `/api/v2/products`, `/api/v2/sales` and `POST /api/v2/products` with `access_token` |

## What the recording shows

Head, scenario B (`files/evidence/probe-appmap-head`):

    POST /users/deactivate -> 200 success=true
    GET  /api/v2/user      -> 200   SELECT oauth_access_tokens WHERE token = ? ; SELECT users WHERE id = ?
    GET  /api/v2/products  -> 200   (empty, the products were soft-deleted by closure)
    GET  /api/v2/sales     -> 200
    POST /api/v2/products  -> 200 success=false   (refused by the stale profile section, sibling case)
    oauth_access_tokens.revoked_at IS NULL

The closure recording (scenario A) contains one revocation: `OauthApplication#revoke_access_tokens_for`
for the mobile application uid, from `User#invalidate_active_sessions!`. No other application's
tokens are touched. `Api::V2::BaseController#current_resource_owner` loads the user by
`resource_owner_id` and does not read `deleted_at`.

Base: closure fails on the stale section (the control), so the same requests answer for an account
that is still open. The code path is identical.

## Why it matters

Self-serve closure is the seller's only revocation control after the fact: a closed account cannot
sign in to the authorized-applications page. The web session is invalidated
(`last_active_sessions_invalidated_at`) but API tokens are not.

## What would close it

`invalidate_active_sessions!` revoking every token and grant for the user, not only the mobile
application's, or `current_resource_owner` refusing a user with `deleted_at` set. Either produces a
401 on the recorded requests, which is the fix trace still to be made (README, "What remains").
