# AppMap behavioral review: gumroad 7784, "Clear the team-member staff flag when an account is closed"

| | |
|---|---|
| Upstream | antiwork/gumroad |
| BASE | `efc357177`, main before the change |
| HEAD | `c8daccf9d`, the squash merge of pull request 7784 |
| Finding | an internal admin API token issued to a staff member keeps working after that member closes their account, on both revisions |
| Track | novel (latent): fails on BASE and HEAD, not reported or fixed upstream when checked 23 Sep 2026 (README, "Is it known upstream") |
| Stack | Ruby 3.4.3, Rails, MySQL 8 and Redis in Docker, rspec request specs, AppMap Ruby agent 1.1.1, AppMap CLI 3.203.0 |
| Recorded | a real PKCE exchange on `POST /internal/admin/auth/exchange`, the bearer token on `GET /internal/admin/whoami` and `GET /internal/admin/users/info?email=`, a real `POST /users/deactivate` as the token's holder, the same two reads again, `POST /internal/admin/auth/revoke`, one more read. No stubs |

## The finding in one paragraph

Gumroad's internal admin API (`/internal/admin/*` on the API host) is authorized by a bearer
`AdminApiToken` that a signed-in staff user mints through a PKCE exchange.
`Api::Internal::Admin::BaseController#authorize_admin_token!` accepts any token that
`AdminApiToken.authenticate` returns, and `authenticate` checks the hash and `active?`, which is
`revoked_at.blank? && !expired?`. Neither reads the holder's row: not `deleted_at`, not
`is_team_member`. When the holder closes their account, `User#deactivate!` invalidates web sessions
and revokes the mobile OAuth application's tokens (`invalidate_active_sessions!`) and, on HEAD,
clears the staff flag; it does not touch `admin_api_tokens`. So a token minted before the closure
keeps answering: `whoami` 200, `users/info?email=` 200 with a buyer's email in the body, on BASE with
the flag still set and on HEAD with the flag cleared. Every use also runs `record_used!`, which
pushes `expires_at` forward (`UPDATE admin_api_tokens SET last_used_at, expires_at` in the
recording), so a token that keeps being used after closure keeps itself alive up to the 90 day hard
cap. Only `POST /internal/admin/auth/revoke`, by the holder of the token, ends it (401 afterwards).

Severity: low. The token is issued only to a signed-in staff user, the sliding TTL is 30 days with
a 90 day hard cap, the holder can revoke it, and closure of a staff account is rare. It is filed
because it is the same shape as the defect PR 7784 fixes (staff authorization surviving account
closure) on the one surface that does not read the flag, and the PR's own description names the
motivating symptom, "an already-issued token kept resolving a closed staff account", without
reaching this token type.

## The evidence

Scenario B of the probe, same lines on both sides (`files/evidence/{base,head}-agent-probe.log`,
same with the agent disabled in `files/evidence/{base,head}-noagent-probe.log`):

```
BASE  probe B before closure: Staffer(deleted=false team_member=true) whoami=200 users/info=200 email_in_body=true
      probe B closure: {status: 200, success: true, message: nil} token_active=true
      probe B after closure: Staffer(deleted=true team_member=true) whoami=200 users/info=200 email_in_body=true
      probe B after revoke: whoami=401
HEAD  probe B before closure: Staffer(deleted=false team_member=true) whoami=200 users/info=200 email_in_body=true
      probe B closure: {status: 200, success: true, message: nil} token_active=true
      probe B after closure: Staffer(deleted=true team_member=false) whoami=200 users/info=200 email_in_body=true
      probe B after revoke: whoami=401
```

The probe's assertion `expect(after_whoami).to eq(401)` fails on both sides (`Expected 200 to eq
401`). The recordings (`files/evidence/probe-{base,head}-token-tree.txt`, from `files/tree.py` over
the sanitized AppMaps in `files/evidence/probe-appmap-{base,head}/`):

    HTTP POST /users/deactivate                        (the token's holder, web host)
      UsersController#deactivate
        UserPolicy#deactivate?
        User#deactivate!
          SQL UPDATE users SET deleted_at = ?, username = ?, flags = ? WHERE id = ?
          User#invalidate_active_sessions!
            SQL UPDATE users SET last_active_sessions_invalidated_at = ? WHERE id = ?
          User#clear_team_member_flags!                (HEAD only)
            SQL UPDATE users SET flags = ? WHERE id = ?
      -> 200
    HTTP GET /internal/admin/whoami                    (same bearer token, API host)
      AdminApiToken.authenticate
        AdminApiToken#active?
          <- true
        <- AdminApiToken
        SQL UPDATE admin_api_tokens SET last_used_at = ?, expires_at = ? WHERE id = ?
      -> 200
    HTTP GET /internal/admin/users/info               -> 200, same path
    HTTP POST /internal/admin/auth/revoke
      AdminApiToken.authenticate ... -> true
        SQL UPDATE admin_api_tokens SET revoked_at = ?, updated_at = ? WHERE id = ?
      -> 200
    HTTP GET /internal/admin/whoami                    -> 401 (authenticate returns nil)

No query touches `admin_api_tokens` inside the closure on either side, and no query reads `users`
inside `authenticate`. The only difference between the sides is the `clear_team_member_flags!`
UPDATE under `deactivate!`, which the token path never consults.

## Intended, confirmed by a recording ✅

- The PR's change itself: on HEAD the closing staffer's row goes `team_member=true` to `false` with
  one `UPDATE users SET flags` inside the `deactivate!` transaction. Reviewed as a control in
  [`controls/gumroad-closed-account-keeps-staff-flag`](../controls/gumroad-closed-account-keeps-staff-flag/).
- Revocation works: after `POST /internal/admin/auth/revoke`, `authenticate` returns nil and the
  next request is 401.

## Unintended 🔴

None introduced by HEAD. The finding is present on BASE and HEAD alike.

## Seen but not claimed as a change

- The fix would be one line in `AdminApiToken.authenticate` or `authorize_admin_token!`
  (`return nil unless actor_user.alive? && actor_user.is_team_member?`), or revoking the actor's
  admin API tokens from `deactivate!` beside the mobile tokens.
- Other OAuth applications' tokens on the Doorkeeper path were not exercised here; that path reads
  the flag HEAD clears.

## Security

An authentication artifact outlives the principal it was issued to. The holder's account is
closed, the staff flag is (on HEAD) cleared, and the internal admin read and write API still
answers the token, returning another user's email. Bounded by the token's own TTL and by revocation.

## Coverage and limits

- `covers --name` for `AdminApiToken.authenticate` and `authorize_admin_token`: `No baseline runs a
  code object matching`. No ordinary gold trace and no project test reaches the token after a
  closure, so the probe is the gold trace for this path.
- `require_admin!` and `authorize_admin_token!` are private before_actions the agent does not
  record under this `appmap.yml`; their effect (the action reached, 200, or not, 401) is in the
  trace, and `AdminApiToken.authenticate` is recorded.
- The same probe with the agent disabled (`APPMAP=false`) gives the same lines and the same
  assertion result on both sides and writes no recording.
- The sanitized recordings went through a second redaction pass (`files/redact_cookies.py`);
  searches for `Bearer ` and the session cookie name return nothing in the copies here.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
