# Gumroad: anyone can write download events against another buyer's purchase, and they land in the dispute evidence

<!-- cover:start -->
## At a glance

Anyone who knows a purchase's id (it appears in receipt and download links) can post fake download events against it, anonymously. Those events are later sent to Stripe as the buyer's access history when the buyer disputes the charge. PR 7928 protected the neighbouring endpoint and left this one. **Access control, web requests, SQL, payments evidence.** Novel, latent on both commits.

![What goes wrong](diagrams/issue-flow.svg)

## What the recordings show

Every call, query and exception below is from the AppMap recordings committed in this folder. The boxes quote the source line behind each step. Drawn with the `appmap-diagram` skill from getappmap/skills; the notes behind them are in [`diagrams/`](diagrams/), so they can be drawn again.

**Before** (BASE `01223f018`): an anonymous post writes events against another buyer's purchase, and they reach the dispute evidence.

![sequence-base](diagrams/sequence-base.png)

**After** (HEAD `e10f290ca`, PR 7928): unchanged. The PR protected `/purchase_custom_fields`, not this endpoint.

![sequence-head](diagrams/sequence-head.png)

## Reproduce it

```sh
./reproduce.sh            # rebuild both commits and compare the committed recordings
RECORD=1 ./reproduce.sh   # also re-run the tests and re-record
```

---
<!-- cover:end -->

track          novel (latent): the code is the same on BASE and HEAD, the defect was not reported or
                   fixed upstream when checked (see "Is it known upstream")
    upstream       antiwork/gumroad
    what it is     Creator commerce platform. After a purchase the buyer gets a download page at
                   /r/<url_redirect token>; that page reports what the buyer did (downloaded, watched,
                   read) to POST /consumption_analytics, and those rows become the "customer accessed
                   the product N times" access log Gumroad submits to Stripe when the buyer disputes
    BASE           01223f018   main before pull request 7928
    HEAD           e10f290ca   main after pull request 7928 (24 Sep 2026), the download page's other
                               write, POST /purchase_custom_fields, now requires the buyer's token
    finding        POST /consumption_analytics with another buyer's purchase external id and any
                   url_redirect_id at all, no login and no token, answers {"success": true} and writes
                   a consumption_events row against that purchase with the caller's event type,
                   platform and timestamp. The row is read by GenerateAccessActivityLogsService and
                   printed in the dispute access log as the customer's own activity
    severity       medium: fabricated, back-dated evidence of a buyer's product access in a chargeback
                   file, writable by anyone who has seen a purchase id, with no record that it was not
                   the buyer
    kind           missing authorization on a write keyed by a caller-supplied id (wrong-owner write)
    review commit  the REVIEW.md in this folder, dated by its commit (see CLAIM.md)
    queue          weekly scan of agent PRs (appmap-rules), gumroad row 7928

The review is in [REVIEW.md](REVIEW.md), the claim in [CLAIM.md](CLAIM.md). The PR under review
added a token check to one of the two writes the download page makes with a purchase id. The blind
probe for the review (stage 5) asked the same question of the other one and found no check on either
side.

## Is it known upstream

Checked 24 Sep 2026 UTC, review recorded 24 Sep 2026 (`files/evidence/tracker-search.txt` has the
raw output). antiwork/gumroad has issues disabled, so the tracker is the pull request list, open and
closed. Searches: "consumption_analytics", "consumption event", "ConsumptionEvent",
"ConsumptionAnalyticsController", "CreateConsumptionEvent", "dispute evidence access log",
"GenerateAccessActivityLogsService", "purchase_id unauthenticated", "fabricated access",
"url_redirect_id purchase_id mismatch", and the same phrases against issues (all empty, issues are
off). PRs that touch this code or its consumer, with dates: 6806, 6841, 6843, 6880 (1 to 3 Aug 2026,
which access records go in the chargeback evidence and how they are formatted), 7043 (4 Aug 2026,
receipt-opened dates in the evidence), 6846 (2 Aug 2026, entitlement checks on the mobile download
and stream API, which does not touch `/consumption_analytics`), 7529 (8 Sep 2026, Discord join
requires a signed-in purchaser), 2026 (Nov 2025, per-page view analytics, closed unmerged).
`git log` on `create_consumption_event.rb` and `consumption_analytics_controller.rb` shows one
commit, the repository's initial import (3 Apr 2025). None of them says the endpoint accepts a
purchase the url_redirect does not belong to, or that the access log can be written by a third
party. Not reported, not fixed: novel. If a report turns up with a date before 24 Sep 2026, this
becomes `reported` and the date goes here.

## What is done

The full chain: finding, claim, local fix, fix trace.

1. **Finding.** REVIEW.md, from the BASE and HEAD recordings of the probe
   (`files/evidence/probe-appmaps-*`), same result with the agent off
   (`files/evidence/probe-*-noagent.txt`).
2. **Claim.** CLAIM.md quotes the review and states the assertion:
   `refuses a consumption event whose purchase_id is not the url_redirect's purchase` in
   `spec/gold_traces/download_page_writes_gold_trace_spec.rb`. On HEAD it fails
   (`files/evidence/claim-on-head.txt`: "Expected true to equal false").
3. **Fix**, local branch of HEAD only, nothing sent upstream (`files/fix/fix.patch`, one file,
   `app/controllers/concerns/create_consumption_event.rb`): load the url_redirect, take the purchase
   from it, refuse a supplied purchase_id that disagrees, refuse a url_redirect that does not exist.
4. **Fix trace.** The claim passes on the fixed branch and is blessed as a gold trace
   (`files/fix/gold_traces/baseline/appmaps/rspec/...refuses...appmap.json`), stable across two
   recordings with the other six (`files/evidence/gold-check-fix.txt`). `review.mjs compare` HEAD
   against the fix (`files/evidence/compare-fix.log`, `compare-head-fix.change-report.json`): one
   trace changed, one new, one new query, `SELECT url_redirects.* WHERE id = ? LIMIT ?`, which is the
   check that was missing. The probe on the fixed branch (`files/evidence/probe-fix-noagent.txt`):
   the foreign-url_redirect request answers `{"success": false}`, the victim's purchase has one
   event, its own, and the access log says "accessed the product 1 time".

## How it was produced

Stages follow the before-and-after protocol, on two worktrees of one clone sharing MySQL, Redis,
Elasticsearch and MinIO in containers, Ruby 3.4.3, agent `appmap` gem, no AI key used.

0. BASE `01223f018` and HEAD `e10f290ca` checked out, `bin/vite build --mode=test` on both,
   `db:seed` for the shared merchant accounts the purchase factories need.
1. Rig replayed from the 7889 case: `appmap.yml`, `gold_traces/manifest.yaml` with four entries
   (license lookup, refund, account closure, product deletion).
2. `covers` on the changed symbols: none of the four baselines ran
   `PurchaseCustomFieldsController`, `ConsumptionAnalyticsController`, or
   `GenerateAccessActivityLogsService`. Two request specs added for coverage in
   `spec/gold_traces/download_page_writes_gold_trace_spec.rb` (buyer answers a post-purchase field
   with a valid token, download page records a consumption event that reaches the access log),
   manifest entries marked "Added for coverage". `covers` after that
   (`files/evidence/covers-*.txt`): 1 of 6 for each. Committed on both sides as `c47179e5a`
   (BASE) and `ddba3206d` (HEAD).
3. `manage.mjs check --record` both sides: 6 traces, stable across two recordings
   (`files/evidence/gold-check-*.txt`).
4. `review.mjs compare --base c47179e5a --head ddba3206d` (`files/evidence/compare.log`): 1
   changed, 0 new, 1 new query on `url_redirects` in the custom-field trace. That is the PR.
5. Probe `spec/gold_traces/download_page_purchase_id_probe_spec.rb`, two scenarios, recorded on
   both sides (`files/evidence/probe-base.txt`, `probe-head.txt`), then with the agent off.
   Scenario A is the PR's path and flips 204 to 404 between the sides. Scenario B is this finding
   and does not change.
6. Claim, fix, fix trace as above, on branch `local-fix/consumption-event-purchase-binding` of the
   HEAD worktree: `61c137036` (fix), `8157a3508`, `c7489f034` (gold traces).

## What is in this folder

    README.md, REVIEW.md, CLAIM.md
    files/base/            appmap.yml, gold_traces (manifest, sanitized baselines), spec/gold_traces at c47179e5a
    files/head/            the same at ddba3206d
    files/fix/             fix.patch, the fixed concern, spec and manifest, the blessed fix trace, at c7489f034
    files/evidence/        probe recordings (sanitized) both sides, probe and no-agent output, covers,
                           gold checks, compare logs and change reports, tracker search, claim failing on HEAD
