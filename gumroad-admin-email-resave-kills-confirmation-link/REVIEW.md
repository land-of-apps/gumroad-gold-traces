# REVIEW: gumroad 8176, the admin API still rotates a pending email's confirmation token on a same-address re-save

Reviewed PR: antiwork/gumroad#8176 "Keep a pending email change's confirmation link valid when Settings is re-saved" (merged 2026-10-05).
BASE aba151933, HEAD 9c751b19a. Review date: 2026-10-06. Read from the sanitized, indexed HEAD recordings of
`spec/gold_traces/pending_email_change_gold_trace_spec.rb` (three examples) with files/fixtree.py; the AppMap MCP tools
were not available as native tools in the session that wrote this.

## What the PR does (HEAD trace, Settings example)

`PUT /settings` with `user[email]` equal to the pending `unconfirmed_email`: `Settings::MainController#update` runs and
the recording shows no `UPDATE users ... confirmation_token` under it and no `Devise.friendly_token`. The later
`GET /users/confirmation?confirmation_token=existing-token` selects the user by that token, updates `email`,
`confirmed_at`, `unconfirmed_email`, runs `User#after_confirmation`, and answers 302 to the settings page. The link
that was mailed before the re-save still confirms the address. On BASE the same request rotates the token and the
same GET answers 302 to root with no notice.

## Finding (HEAD trace, admin API example), latent on both sides

`POST /internal/admin/users/update_email` with `new_email` equal to the same pending address:

```
Api::Internal::Admin::UsersController#update_email
  Devise.friendly_token                                   <- new token
  SQL UPDATE users SET confirmation_token = ?, confirmation_sent_at = ? WHERE id = ?
  User::AsyncDeviseNotification#send_devise_notification  <- MailDeliveryJob (x2)
  <- {"success":true, ...}
-> 200
GET /users/confirmation?confirmation_token=existing-token
  ConfirmationsController#show
    SQL SELECT users.* WHERE confirmation_token = ? LIMIT ?   <- no row
  -> 302 (root, "This confirmation link is no longer valid")
```

The guard the PR added to `Settings::MainController#update` (restore `email` when it equals `unconfirmed_email`)
has no counterpart in the admin controller: it assigns `user.email = params[:new_email]` and saves, which Devise
treats as a new reconfirmation. Every re-submission of the same pending address through the admin tool issues a new
token, enqueues new mail, and kills the link the user already holds, which is exactly the loop the PR's description
reports for Settings. The third example (a different address) rotates the token on both sides, as intended.

## Classification

Latent, unchanged by the PR: the admin example fails identically on BASE and HEAD
(`Expected "<generated>" to eq "existing-token"`, no success notice, email unchanged).
