# Gumroad: the OAuth failure route still turns any link into a site notice or a blank popup page

<!-- cover:start -->
## At a glance

Anyone can craft a Gumroad link to `/users/auth/failure?error_description=<any text>` that lands a visitor on the payments settings page showing that text as Gumroad's own notice, or a link that answers a blank self-closing popup. PR 8157 fixed a 500 on this route but its guard sits after the branches that do this. **Web requests, content injection (phishing aid).** Novel, latent on both commits; chain complete with a local fix.

![What goes wrong](diagrams/issue-flow.svg)

## What the recordings show

Every call, query and exception below is from the AppMap recordings committed in this folder. The boxes quote the source line behind each step. Drawn with the `appmap-diagram` skill from getappmap/skills; the notes behind them are in [`diagrams/`](diagrams/), so they can be drawn again.

**With the bug** (HEAD `34b2b79e4`, PR 8157): the request goes to the payments branch and redirects with the caller's text as the notice.

![sequence-head](diagrams/sequence-head.png)

**With the fix** (local branch): a request without a strategy is sent to login, and the text is not shown.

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
    what it is     Creator commerce platform. `/users/auth/failure` is a real route (GET and POST) that OmniAuth
                   redirects to when a provider flow fails. PR 8157 stops it answering 500 when a request arrives
                   with no `omniauth.error.strategy`, by redirecting such a request to login
    BASE           99be1a694   main before pull request 8157
    HEAD           34b2b79e4   main after pull request 8157 (2 Oct 2026)
    finding        the new guard sits in the last branch of `User::OmniauthCallbacksController#failure`; a
                   strategy-less `GET /users/auth/failure?error_description=<text>` is still redirected to
                   `/settings/payments` with `<text>` as `flash[:notice]`, and a strategy-less
                   `GET /users/auth/failure?state=async_link_twitter_account` still renders the 200 self-closing
                   popup page
    severity       low-medium: anyone can mint a gumroad.com link that shows a visitor arbitrary text as the
                   site's own notice (on the payments settings page, or on the login page when logged out, since
                   the flash survives the sign-in redirect), a phishing primitive on the domain; the popup page
                   is a harmless oddity
    kind           same entry point, guard placed after the branches it should protect; the PR's premise ("a
                   request that never started an OAuth flow reaches the action") applies to every branch that
                   reads only `params`
    descends from  the blind review of pull request 8157
    queue          recent merged Gumroad PRs, 6 Oct 2026

The review is in [REVIEW.md](REVIEW.md). No gold trace reached the failure route, so a request spec with four
examples was added: the bare strategy-less request (the PR's own flow), the same request with `error_description`,
the same with the async Twitter `state`, and a real Stripe Connect failure carrying a strategy. The HEAD recording
of the bare example is `failure -> redirect_to -> 302 http://127.0.0.1/login`; of the `error_description` example,
`failure -> redirect_to -> 302 http://127.0.0.1/settings/payments` with the caller's text as the notice; of the
`state` example, `failure -> render_to_body -> async_link_twitter_account.html.erb -> 200`
(`files/evidence/head-tree.txt`).

Latent, not introduced: on BASE the two parameter examples fail the same way, and the bare example ends in
`failure !! NoMethodError`, which is the 500 8157 fixed (`files/evidence/probe-on-base.txt`, `base-tree.txt`).

## Is it known upstream

Checked 6 Oct 2026 20:35 UTC, review committed 6 Oct 2026 20:36 UTC (`8751fc8` in goldtrace-examples).
antiwork/gumroad has issues disabled, so the tracker is the pull request list (open and closed).
Searches: "auth/failure", "omniauth failure", "error_description", "async_link_twitter_account",
"omniauth.error.strategy", "OmniauthCallbacksController failure", "flash notice injection", "open redirect oauth".
Results: 8157 itself (merged 2 Oct 2026, the bare 500 only); 7563, 7541, 7985, 8129 touch OAuth connect flows
without this route's parameter branches; 5410 (device authorization) and 4943 (X login) introduce
`error_description` handling and the async Twitter state as features. No report of the parameter paths.
Not reported, not fixed: novel. If a report with a date before 6 Oct 2026 turns up, this becomes `reported`
and the date goes here.

## What is done and what remains

The chain is complete; nothing remains for this case.

| step | where |
| --- | --- |
| REVIEW, written from the recordings | `REVIEW.md`, committed `8751fc8` (6 Oct 2026 20:36 UTC) |
| dated tracker search | "Is it known upstream" above |
| CLAIM, quoting the review | `CLAIM.md` (`0260635`); the assertion is `files/fix/spec/gold_traces/oauth_failure_without_strategy_gold_trace_spec.rb` |
| local fix | `files/fix/fix.patch`: the PR's own guard moved to the first line of `failure`, before any branch reads `params`; branch `appmap-fix-8157` = HEAD + `7de261ab3` (fix and spec) + `f944b05f9` (fix traces); HEAD baselines in `0471828fa`, `f4fbce9ff` |
| fix trace | `files/fix/gold_traces/baseline/appmaps/rspec/` (sanitized, cookies redacted), stable across two recordings, compared against HEAD in `files/evidence/compare-head-fix.log` |

Expected on HEAD: `Expected response to be a redirect to <http://127.0.0.1/login> but was a redirect to
<http://127.0.0.1/settings/payments>` and `Expected "Your payouts are on hold until you verify at evil.example"
to be nil` on the `error_description` example, `Expected response to be a <3XX: redirect>, but was a <200: OK>`
on the `state` example, the other two pass (`files/evidence/probe-on-head.txt`). Expected on the fix:
`4 examples, 0 failures` (`claim-on-fix-noagent.txt`); `fix-tree.txt` shows all four examples as
`failure -> redirect_to -> 302` with no `render_to_body`, the Stripe Connect one still to `/settings/payments`
(the gold-trace manager sanitizes without an allow list, so redirect targets are tokens there; the targets are
in the spec output and in `head-tree.txt`, whose recordings were sanitized with `--allow-file files/evidence/allow.txt`);
the compare says `0 changed, 2 new, 0 removed` (the two claim examples exist only on the fix side because they
fail on HEAD and were not blessed there; the bare and Stripe traces are byte-for-byte the HEAD baselines).
`spec/controllers/user/omniauth_callbacks_controller_spec.rb` on the fix: 71 examples, 1 failure,
"throws error if stripe account is from an unsupported country", which fails identically on untouched HEAD
(`AbstractController::ActionNotFound`, `omniauth-spec-unsupported-country-on-head.txt`), so it is not the fix's.

Nothing is sent upstream; the fix branch exists only to show what the trace looks like once the cause is removed.

## Reproduce

Rig Gumroad as in [../gumroad-consumption-event-written-to-any-purchase/README.md](../gumroad-consumption-event-written-to-any-purchase/README.md)
(Docker services, mise Ruby 3.4.3 and Node 22 on PATH, `~/.appmap/bin` on PATH, the db:seed trap,
`bin/vite build --mode test` once per worktree), with branch `appmap-head-8157` at `34b2b79e4` plus the
AppMap config and `gold_traces/` commits, then:

    REPO=/path/to/gumroad ./reproduce.sh              # claim spec on HEAD (2 failures), fix applied, claim spec (passes)
    REPO=/path/to/gumroad BASE=1 ./reproduce.sh       # first runs the spec on BASE (3 failures, incl. the PR's own 500)
    REPO=/path/to/gumroad RECORD=1 ./reproduce.sh     # plus the fix traces, stability check, tree and compare
    REPO=/path/to/gumroad AGENT=0 ./reproduce.sh      # same result with the AppMap gem disabled

Without the rig, the finding is also visible by hand on any checkout at or after 34b2b79e4:
`curl -i 'http://localhost:3000/users/auth/failure?error_description=hello'` answers 302 to `/settings/payments`
and the next page shows "hello" as the notice.

## Evidence

    files/evidence/head-traces/, base-traces/   sanitized HEAD and BASE recordings of the four examples
    files/evidence/head-tree.txt, base-tree.txt  trees of those recordings, with the redirect target
    files/evidence/probe-on-head.txt, probe-on-base.txt, claim-on-fix-noagent.txt
    files/evidence/omniauth-spec-on-fix.txt, omniauth-spec-unsupported-country-on-head.txt
    files/evidence/gold-update-head.txt, gold-update-fix.txt, gold-check-fix.txt, compare-head-fix.log
    files/evidence/fix-tree.txt                  tree of the four fix traces
    files/fix/                                   fix.patch, the patched controller, the claim spec, the manifest and the fix baselines

Recordings were sanitized with `appmap sanitize` (the BASE/HEAD ones with `--allow-file` keeping the route path and
the two redirect targets verbatim), then the array-valued `set-cookie` headers that the sanitizer leaves in place
(getappmap/appmap-js#2404) were redacted with `files/redact_cookies.py`. The AppMap MCP tools were not available
in the session that produced this case, so the recordings were read with `files/fixtree.py` after `appmap index`;
one HEAD recording was also opened directly in Python once, to read its `location` header while choosing the allow list.
