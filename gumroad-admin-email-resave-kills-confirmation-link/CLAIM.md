# CLAIM

Quoting REVIEW.md (review date 2026-10-06, HEAD 9c751b19a of antiwork/gumroad#8176):

> The guard the PR added to `Settings::MainController#update` (restore `email` when it equals `unconfirmed_email`)
> has no counterpart in the admin controller: it assigns `user.email = params[:new_email]` and saves, which Devise
> treats as a new reconfirmation. Every re-submission of the same pending address through the admin tool issues a new
> token, enqueues new mail, and kills the link the user already holds.

Claim: with a user whose `unconfirmed_email` is pending and whose `confirmation_token` was already mailed,
`POST /internal/admin/users/update_email` with `new_email` equal to that pending address leaves
`confirmation_token` unchanged, and the previously mailed `GET /users/confirmation?confirmation_token=<old>`
still confirms the address. A different `new_email` must still rotate the token.

Failing example on HEAD (and BASE): `spec/gold_traces/pending_email_change_gold_trace_spec.rb`,
"admin API re-submitting the pending address keeps the token and the mailed link still confirms it".

Expected after the local fix (files/fix/users_controller.rb, an `email` restore mirroring the PR's Settings guard):
the example passes; the fix trace shows `Api::Internal::Admin::UsersController#update_email` with no
`Devise.friendly_token` and no `UPDATE users SET confirmation_token`, and the confirmation GET updating `email`;
the different-address example is unchanged.
