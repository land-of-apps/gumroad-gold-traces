# Gumroad: re-submitting a pending email through the admin API still kills the confirmation link the user holds

<!-- cover:start -->
## At a glance

PR 8176 stopped Settings from killing a pending email's confirmation link when the same address is re-saved. The internal admin API has the same path and was not fixed: re-submitting the same pending address mints a new token and mails again, so the link the user holds stops working. **Credentials (confirmation tokens), web requests, SQL.** Novel, latent; chain complete with a local fix and its trace.

![What goes wrong](diagrams/issue-flow.svg)

## What the recordings show

Every call, query and exception below is from the AppMap recordings committed in this folder. The boxes quote the source line behind each step. Drawn with the `appmap-diagram` skill from getappmap/skills; the notes behind them are in [`diagrams/`](diagrams/), so they can be drawn again.

**With the bug** (HEAD `9c751b19a`, after PR 8176): the admin re-submit rotates the token, and the mailed link finds no user.

![sequence-head](diagrams/sequence-head.png)

**With the fix** (local branch): the same re-submit keeps the token, and the mailed link confirms the address.

![sequence-fix](diagrams/sequence-fix.png)

## Reproduce it

```sh
./reproduce.sh            # rebuild both commits and compare the committed recordings
RECORD=1 ./reproduce.sh   # also re-run the tests and re-record
```

Full requirements and steps: [Reproduce](#reproduce).

---
<!-- cover:end -->

track          novel (latent, unchanged by HEAD), chain complete (REVIEW, tracker search, CLAIM, local fix, fix trace):
                   fails identically on BASE and HEAD, not reported or fixed upstream when checked
    upstream       antiwork/gumroad
    what it is     Creator commerce platform. Changing an account email is reconfirmable (Devise): the new address
                   waits in `unconfirmed_email` with a mailed `confirmation_token`. PR 8176 stops Settings from
                   rotating that token when the same pending address is saved again, because each rotation retired
                   the link already in the user's inbox
    BASE           aba151933   main before pull request 8176
    HEAD           9c751b19a   main after pull request 8176 (5 Oct 2026 05:09 UTC)
    finding        `POST /internal/admin/users/update_email` with `new_email` equal to the address already pending
                   issues a new `confirmation_token`, enqueues two confirmation mails, answers `success: true`, and
                   the link mailed before the call is refused (`This confirmation link is no longer valid`)
    severity       low-medium: the support tool used to help a user stuck in exactly this loop re-creates the loop;
                   each use silently invalidates the mail the user is about to click, and sends another
    kind           sibling without the guard; the PR taught `Settings::MainController#update` to restore `email`
                   when it equals `unconfirmed_email` and left `Api::Internal::Admin::UsersController#update_email`
                   assigning and saving the address as before
    descends from  the blind review of pull request 8176
    queue          recent merged Gumroad PRs, 6 Oct 2026

The review is in [REVIEW.md](REVIEW.md). No gold trace reached a reconfirmation, so a request spec with three
examples was added: Settings re-save of the pending address (the PR's own flow), admin API re-submit of the
pending address, admin API with a different address. The HEAD recording of the Settings example shows
`Settings::MainController#update` with no `confirmation_token` write and the old link confirming
(`UPDATE users SET email = ?, confirmed_at = ?, unconfirmed_email = ?`). The HEAD recording of the admin
example shows `update_email -> Devise.friendly_token -> UPDATE users SET confirmation_token = ?,
confirmation_sent_at = ?`, two `MailDeliveryJob`s, then the old link's `SELECT ... WHERE confirmation_token = ?`
finding no row and a 302 to root (`files/evidence/head-tree.txt`).

Latent, not introduced: on BASE the admin example fails the same way, and the Settings example fails too,
which is the bug 8176 fixed (`files/evidence/probe-on-base.txt`, `base-tree.txt`).

## Is it known upstream

Checked 6 Oct 2026 20:12 UTC, review committed 6 Oct 2026 20:18 UTC (`c74251d` in goldtrace-examples).
antiwork/gumroad has issues disabled, so the tracker is the pull request list (open and closed).
Searches: "confirmation token admin", "update_email confirmation", "pending email confirmation link",
"unconfirmed_email admin", "confirmation link invalid admin", "reconfirmation token rotate".
Results: 8176 itself (merged 5 Oct 2026) and 8177 (closed draft, same change, Settings only), both citing the
private report antiwork/gumroad-private#3260 about Settings; 4726, 8075, 6426, 5310 are unrelated. Neither
touches `app/controllers/api/internal/admin/users_controller.rb`. Not reported, not fixed: novel. If a report
with a date before 6 Oct 2026 turns up, this becomes `reported` and the date goes here.

## What is done and what remains

The chain is complete; nothing remains for this case.

| step | where |
| --- | --- |
| REVIEW, written from the recordings | `REVIEW.md`, committed `c74251d` (6 Oct 2026 20:18 UTC) |
| dated tracker search | "Is it known upstream" above |
| CLAIM, quoting the review | `CLAIM.md`; the assertion is `files/fix/spec/gold_traces/pending_email_change_gold_trace_spec.rb` |
| local fix | `files/fix/fix.patch`: `update_email` restores `email` when, after assignment, it equals `unconfirmed_email` and the record is valid, the same guard 8176 gave Settings; branch `appmap-fix-8176` = HEAD + `f411ca488` (fix and spec) + `1120f668a` (fix traces); HEAD baselines in `afc434853` |
| fix trace | `files/fix/gold_traces/baseline/appmaps/rspec/` (sanitized, cookies redacted), stable across two recordings, compared against HEAD in `files/evidence/compare-head-fix.log` |

Expected on HEAD: `Expected "<generated>" to eq "existing-token"`, `Expected nil to eq "Your account has been
successfully confirmed!"`, `Expected "test@example.com" to eq "new@example.com"` on the admin re-submit
example, the other two pass (`files/evidence/probe-on-head.txt`). Expected on the fix: `3 examples, 0
failures` (`claim-on-fix-noagent.txt`); `fix-tree.txt` shows `update_email` with no `Devise.friendly_token`
and no `confirmation_token` write, the old link's GET updating `email`, and the different-address example
still rotating; the compare says `1 changed, 1 new, 0 removed` (the re-submit trace exists only on the fix side because it fails on HEAD and was not blessed there; the different-address trace differs only in its `UPDATE users` column list, `updated_at` is no longer touched because the fix's `valid?` runs before the save, and it still rotates the token; the Settings trace is byte-for-byte the HEAD baseline). The two scanner findings in that log, `update-in-get-request` on `GET /users/confirmation`, are Devise's confirmation design and appear identically in the Settings trace on both sides. The 435 examples of
`spec/controllers/api/internal/admin/users_controller_spec.rb` still pass on the fix (`admin-users-spec-on-fix.txt`).

Nothing is sent upstream; the fix branch exists only to show what the trace looks like once the cause is removed.

## Reproduce

Rig Gumroad as in [../gumroad-consumption-event-written-to-any-purchase/README.md](../gumroad-consumption-event-written-to-any-purchase/README.md)
(Docker services, mise Ruby 3.4.3 and Node 22 on PATH, `~/.appmap/bin` on PATH, the db:seed trap,
`bin/vite build --mode test` once per worktree), with branch `appmap-head-8176` at `9c751b19a` plus the
AppMap config and `gold_traces/` commits, then:

    REPO=/path/to/gumroad ./reproduce.sh              # claim spec on HEAD (1 failure), fix applied, claim spec (passes)
    REPO=/path/to/gumroad BASE=1 ./reproduce.sh       # first runs the spec on BASE (2 failures, incl. the PR's own)
    REPO=/path/to/gumroad RECORD=1 ./reproduce.sh     # plus the fix traces, stability check, tree and compare
    REPO=/path/to/gumroad AGENT=0 ./reproduce.sh      # same result with the AppMap gem disabled

## Evidence

    files/evidence/head-traces/, base-traces/   sanitized HEAD and BASE recordings of the three examples
    files/evidence/head-tree.txt, base-tree.txt  trees of those recordings
    files/evidence/probe-on-head.txt, probe-on-base.txt, claim-on-fix-noagent.txt, admin-users-spec-on-fix.txt
    files/evidence/gold-update-head.txt, gold-update-fix.txt, gold-check-fix.txt, compare-head-fix.log
    files/evidence/fix-tree.txt                  tree of the three fix traces
    files/fix/                                   fix.patch, the patched controller, the claim spec, the manifest and the fix baselines

Recordings were sanitized with `appmap sanitize`, then the array-valued `set-cookie` headers that the
sanitizer leaves in place (getappmap/appmap-js#2404) were redacted with `files/redact_cookies.py`. The
AppMap MCP tools were not available in the session that produced this case, so the recordings were read
with `files/fixtree.py` after `appmap index`.
