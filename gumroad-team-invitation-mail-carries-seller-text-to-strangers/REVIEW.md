# Gumroad PR #7760, reviewed from its runtime behavior

**Verdict: the PR closes a latent defect that was live on base. On base, any account, including
one that has never been reviewed and has no products, can type a stranger's address into the
team-invitation form and Gumroad sends that stranger an email from `noreply@gumroad.com` whose
subject line and body are the seller's own display name. With the name set to a fake charge
notice and a callback number, the recording shows the subject `"GeekSquad charge of $499.99
posted, call 1-800-555-0100 to cancel has invited you to join geeksq"` delivered, 200, `success
true`. Revoking an invitation and inviting again recycles the allowance: after three invitations
and one revocation a fourth is created and mailed (4 rows, 4 mails). On head the subject is the
site's own text, the body identifies an unreviewed inviter by email only, and the fourth
invitation is refused before any row or mail (3 rows, 3 mails).** ⚫→✅ on the one finding, no 🔴.

| | |
| --- | --- |
| Upstream | [antiwork/gumroad#7760](https://github.com/antiwork/gumroad/pull/7760) "Stop team invitations from carrying seller-written text to strangers", squash-merged 2026-09-17 17:56 EDT as `047adeb83` |
| Base (2026-09-17 17:22 EDT) | `c9cc62fbf`, main before the PR (its parent commit) |
| Head (2026-09-17 17:56 EDT) | `047adeb8332ff26aaf1650fa200aafe6155c2948`, main after the PR |
| Recorded on | 2026-09-22, both revisions on the same machine, same MySQL 8, Redis, Elasticsearch and MinIO containers, same agent, plus one base run with no agent |
| Diff | 4 production files: `Settings::Team::InvitationsController` (a total cap for unreviewed sellers, a `refuse_inactive_sender` before_action), `TeamInvitationThrottle` (`trusted_sender?`, `unreviewed_limit_reached?`, `UNREVIEWED_TOTAL_LIMIT = 3`), `TeamMailer#invite` (fixed subject, name only for trusted senders) and its view. Plus mailer, service and controller specs |
| Stack | Ruby 3.4.3, Rails, MySQL 8 in Docker, Redis (the per-window throttle), rspec request specs, AppMap Ruby agent 1.1.1, AppMap CLI 3.203.0 |
| Recorded | Real `POST /settings/team/invitations.json` and `PUT .../resend_invitation.json` through routing, CSRF-off, Devise sign-in, policy, throttle, the `team_invitations` INSERT and the mail job performed inline into Action Mailer's test deliveries. No stubs |

## The finding in one paragraph

A seller is created with `user_risk_state: not_reviewed` (where every new account starts), username
`geeksq`, and display name `"GeekSquad charge of $499.99 posted, call 1-800-555-0100 to cancel"`
(the name validation only forbids colons). Signed in, the seller posts one invitation for
`stranger@example.com` with role admin. On both sides the request runs
`InvitationsController#create → TeamInvitationPolicy#create? → TeamInvitationThrottle.check`
(the Redis per-window cap, 10/hour and 50/day, present on both sides) and inserts the
`team_invitations` row, 200 `success true`, then the enqueued `TeamMailer#invite` is performed.
On base the mailer calls `User#display_name` and the delivered mail has the seller's text as its
subject and in its body (`name_in_subject true, name_in_body true`). On head the mailer calls
`TeamInvitationThrottle.trusted_sender?` instead, which is false for an unreviewed seller, the
subject is `"You've been invited to join geeksq on Gumroad"` and the body names the inviter by
email (`name_in_subject false, name_in_body false, email_in_body true`). Second scenario, same
seller: three invitations, `update_as_deleted!` on the first, a fourth `POST`. Base: the fourth
runs the same path, inserts a fourth row and mails a fourth stranger (`invitations 4, alive 3,
deliveries 4`). Head: `unreviewed_limit_reached?` counts all four rows including the revoked one,
`3 >= 3`, the controller returns 200 `success false` with the review message before
`TeamInvitationThrottle.check` and before any INSERT (`invitations 3, alive 2, deliveries 3`).

Severity: medium. The mail is sent from Gumroad's own domain to an address the seller chose, and
the seller controls its subject line and the first words of its body. The PR's description says
this was found because the mail provider flagged 504k such messages from 62 accounts and
threatened to suspend the account's sending. The per-window throttle on base bounds the rate
(60 a day per account) but not the content and not the number of accounts. No data is exposed and
no authorization is bypassed: the defect is that an unreviewed account gets the platform's
sending reputation for free text.

## The evidence

The probe fails on base and passes on head (`files/{base,head}/gold_traces/evidence/probe/probe.log`):

```
BASE  probe unreviewed sender mail: {status: 200, success: true, deliveries: 1,
        subject: "GeekSquad charge of $499.99 posted, call 1-800-555-0100 to cancel has invited you to join geeksq",
        name_in_subject: true, name_in_body: true, email_in_body: true}
      probe unreviewed sender fourth invitation: {status: 200, success: true, error: nil, invitations: 4, alive: 3, deliveries: 4}
      3 examples, 2 failures
HEAD  probe unreviewed sender mail: {status: 200, success: true, deliveries: 1,
        subject: "You've been invited to join geeksq on Gumroad",
        name_in_subject: false, name_in_body: false, email_in_body: true}
      probe unreviewed sender fourth invitation: {status: 200, success: false,
        error: "New accounts can have up to 3 team invitations while the account is being reviewed. Please contact support if you need more.",
        invitations: 3, alive: 2, deliveries: 3}
      3 examples, 0 failures
```

Each line is logged from the application's state (response body, `team_invitations` rows,
`ActionMailer::Base.deliveries`) before the assertions run, so a failing assertion does not erase it.

The request path from the recordings (`files/evidence/{base,head}-tree.txt`, from `files/tree.py`),
the fourth invitation and the mail:

    BASE  HTTP POST /settings/team/invitations.:format
            Settings::Team::InvitationsController#create
              Settings::Team::TeamInvitationPolicy#create?
              TeamInvitationThrottle.check                       Redis per-window cap, passes
              SQL INSERT INTO `team_invitations` ...             the fourth row
            -> 200
              TeamMailer#invite
                User#display_name                                the seller's text, into subject and body

    HEAD  HTTP POST /settings/team/invitations.:format
            User#account_active?                                 refuse_inactive_sender, passes
            Settings::Team::InvitationsController#create
              Settings::Team::TeamInvitationPolicy#create?
              TeamInvitationThrottle.unreviewed_limit_reached?
                TeamInvitationThrottle.trusted_sender?           false: not_reviewed
            -> 200                                               success false, no check, no INSERT, no mail
              TeamMailer#invite                                  (the three earlier ones)
                TeamInvitationThrottle.trusted_sender?           false: email instead of display_name

The same probe with the agent disabled (`APPMAP=false`, no recording written) on base: `3 examples, 2 failures`,
the same logged state (`files/evidence/base-noagent-probe.log`). The base failures are assertions
on the delivered mail and the row count, not on a trace.

## Intended, confirmed by a recording ✅

- The subject of the invitation mail no longer contains anything the seller wrote. The body of an
  unreviewed seller's invitation identifies them by email, and the email appears once (the view's
  `if @seller_name != @seller_email`).
- An unreviewed seller stops at three invitations in total, revoked ones counted, and the refusal
  comes before the Redis throttle reservation, before the INSERT and before any mail. The
  response has the same `{ success: false, error_message }` shape as a validation failure.
- The first three invitations are unchanged in every way except the mail content: same policy
  call, same throttle check, same INSERT.

## Unintended 🔴

None. The two recordings are identical up to the calls the diff adds.

## Seen but not claimed

- The new `refuse_inactive_sender` before_action is not what refuses a suspended seller. On both
  sides the suspended seller's `PUT .../resend_invitation.json` is answered 200 `{ success: false,
  error_message: "You can't perform this action because your account has been suspended." }`
  with zero deliveries, and the recording shows no `InvitationsController` frame and no
  `User#account_active?` call: `ApplicationController#check_suspended` (a before_action on every
  non-GET request by a suspended user) answers first. The PR's own guard, which would answer 403,
  is reached only by a state `check_suspended` does not cover (a deleted account whose session
  survived). Redundant on the path recorded here, not wrong.
- Accepted invitations also count toward the three, so a new seller whose three invitees all
  accept cannot invite a fourth until reviewed. That is what the PR says it wants ("anything past
  that waits for review"). The review notes it because the message tells the seller to contact
  support, not that review lifts the cap.
- `TeamMailer#invitation_accepted` still puts the accepting user's display name in a subject (to
  the seller who invited them). Named in the PR as out of scope, not exercised here.

## Security

The change adds a trust decision (`trusted_sender?` = `compliant? && account_active?`) in two
places, the mailer and the cap, and the recordings show both evaluate it for the unreviewed
seller and take the untrusted branch. No authorization on the path is removed or weakened, and
`TeamInvitationPolicy#create?` runs on both sides.

## Coverage and limits

- Two gold traces (the license-key lookup request and the ordinary refund under frozen time), both
  stable across two recordings on both revisions (`Checked 2 trace(s): suitable and stable`).
  The compare between the revisions reports `Traces: 0 changed, 0 new, 0 removed. SQL: 0 new
  queries, 0 removed. API: no breaking change.` `covers --name TeamInvitation`, `TeamMailer`,
  `InvitationsController`: `No baseline runs a code object matching` each. The changed code is
  reached by no ordinary gold trace; that gap, plus the diff, named the probe, and the probe is
  the gold trace for this area.
- One seller shape (`not_reviewed`, no products) and one invitation role. The compliant-seller
  branch (display name shown in the body, per-window cap only) and the once-compliant-now-suspended
  mailer fallback are covered by the PR's own mailer and service specs, not recorded here.
- Mail is Action Mailer's test delivery; what the provider does with the message is outside the
  recording. The Redis throttle runs against a real Redis (flushed before each example).
- The request helper on this host does not carry the session cookie between requests, so the
  probe signs in before each request. Rails' CSRF check is switched off around the examples;
  the JSON routes are otherwise reached as a browser would reach them.
- The head baseline files under `files/head/gold_traces/baseline` have the same behavioral digest
  as base's.

## Reproduce

`reproduce.sh` in this directory: lays the recording setup, manifest, baseline and probe onto
both commits in a local clone, runs the probe on each (with `RECORD=1`, re-records the gold
traces and runs `covers`), prints the logged state and the request trees, and compares the
committed gold traces between the sides. `AGENT=0` runs the probe with the agent disabled.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
