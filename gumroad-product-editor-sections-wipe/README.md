# Gumroad: one bad section id in the product editor's request wipes the product's profile sections

<!-- cover:start -->
## At a glance

The product editor's section route never checks the section ids it is sent. One id that does not decode (or another seller's id) is stored in the product, and every section the product actually had is hard-deleted, with a 204. PR 8192 added these checks to the new API route only. **Data integrity, SQL, web requests.** Novel, latent on both commits; chain complete with a local fix.

![What goes wrong](diagrams/issue-flow.svg)

## What the recordings show

Every call, query and exception below is from the AppMap recordings committed in this folder. The boxes quote the source line behind each step. Drawn with the `appmap-diagram` skill from getappmap/skills; the notes behind them are in [`diagrams/`](diagrams/), so they can be drawn again.

**With the bug** (HEAD `195a7a961`, PR 8192): the bad id is stored as `null` and both of the product's sections are deleted. 204.

![sequence-head](diagrams/sequence-head.png)

**With the fix** (local branch): the id that does not decode is refused with 422 before anything is written.

![sequence-fix](diagrams/sequence-fix.png)

## Reproduce it

```sh
./reproduce.sh            # rebuild both commits and compare the committed recordings
RECORD=1 ./reproduce.sh   # also re-run the tests and re-record
```

Full requirements and steps: [Reproduce](#reproduce).

---
<!-- cover:end -->

track          novel (latent), chain complete (REVIEW, tracker search, CLAIM, local fix, fix trace): the code is
                   the same on BASE and HEAD, the defect was not reported or fixed upstream when checked (see "Is it known upstream")
    upstream       antiwork/gumroad
    what it is     Creator commerce platform. A product's storefront is made of profile sections; the product editor
                   saves their order with PUT /links/:id/sections, and PR 8192 adds an API twin for the store agent
    BASE           44bda0edd   main before pull request 8192
    HEAD           195a7a961   main after pull request 8192 (6 Oct 2026 18:25 UTC)
    finding        `LinksController#update_sections` takes the submitted section ids without checking that they decode or
                   that they belong to the product, writes them (another seller's id, or `null`) into `links.json_data`,
                   and then hard-deletes every section of the product that is not in that list, answering 204
    severity       low to medium: the caller is already allowed to edit the product (seller, or a collaborator with edit
                   rights), so this is unrecoverable data loss on malformed input rather than a privilege boundary; the input
                   shape (a stale or mangled id from a second tab, an agent, or a client built on the route) is ordinary
    kind           write path trusts unvalidated identifiers; a sibling route missing the guard the PR added
    descends from  the blind review of pull request 8192, whose own route refuses both inputs (`refuses a section that
                   belongs to another product` and the undecodable-id examples in spec/controllers/api/v2/links_controller_sections_spec.rb)
    queue          recent merged Gumroad PRs, 6 Oct 2026

The review is in [REVIEW.md](REVIEW.md). PR 8192 adds `PUT /api/v2/products/:id/sections` with decrypt
validation, an ownership check under `with_lock`, duplicate and stale-list refusal. `covers` showed no gold
trace reaching the dashboard sibling `LinksController#update_sections`, so a plain request spec was added
for it (the gold trace `reorders the product's own sections`, stable on both revisions). Read side by side,
the API recording stops before `Link#sections=` on a foreign id; the dashboard recording goes
`ObfuscateIds.decrypt` -> `Link#sections= <- [82]` -> `UPDATE links SET json_data ... "sections":[82]` ->
`DELETE FROM seller_profile_sections WHERE id = 80`, `... = 81` -> 204. With an id that does not decode the
stored list is `[null]` and the same two deletes follow. Identical on BASE and HEAD.

## Is it known upstream

Checked 6 Oct 2026 19:03 UTC, review committed 6 Oct 2026 19:08 UTC. antiwork/gumroad has issues
disabled, so the tracker is the pull request list (open and closed). Searches: "update_sections",
"product sections deleted", "profile sections disappeared product", "sections lost product editor",
"links_controller sections". Results that touch sections: 8192 (this PR, API route only), 7627 (13 Sep,
collaborator thumbnails), 5576 (25 Jun, strip deleted product ids from sections), 5248 and 4161 (nil
featured product), 5581 (backfill migration). None is about the editor route accepting foreign or
undecodable ids or destroying the product's sections. On `origin/main` at `195a7a961` the route is
unchanged (`Array(params[:sections]).map! { ObfuscateIds.decrypt(_1) }` with no check). Not reported,
not fixed: novel. If a report turns up with a date before 6 Oct 2026, this becomes `reported` and the
date goes here.

## What is done and what remains

The chain is complete; nothing remains for this case.

| step | where |
| --- | --- |
| REVIEW, written from the recordings | `REVIEW.md`, committed `eb181dbc8` in the rig (6 Oct 2026 19:08 UTC) |
| dated tracker search | "Is it known upstream" above |
| CLAIM, quoting the review | `CLAIM.md`; the assertion is `files/fix/spec/gold_traces/product_sections_dashboard_gold_trace_spec.rb`, three examples: the legitimate reorder and the two findings |
| local fix | `files/fix/fix.patch` (`LinksController#update_sections`: refuse an id that does not decode, lock the product, refuse any id outside its own sections, then write and delete), branch `appmap-fix` = HEAD + `3a0576b7d` |
| fix trace | `files/fix/gold_traces/baseline/appmaps/rspec/` (sanitized, cookies redacted), stable across two recordings, compared against HEAD in `files/evidence/compare-head-fix.log` |

Expected on HEAD: `Expected [<id>] not to include <id>`, `Expected [nil] not to include nil`, `Expected 0 to eq 2` (`files/evidence/claim-on-head.txt`).
Expected on the fix: `3 examples, 0 failures` (`claim-on-fix-noagent.txt`); `fix-tree.txt` shows `SELECT links ... FOR UPDATE`, `SELECT seller_profile_sections.id ... WHERE product_id = ?`, then `-> 422` with no `UPDATE links` and no `DELETE` on the two finding examples, and the reorder example unchanged at 204; the compare says `1 changed, 2 new` (the reorder trace gained the lock and the ownership read).

Nothing is sent upstream; the fix branch exists only to show what the trace looks like once the
cause is removed.

## Reproduce

Rig Gumroad as in [../gumroad-consumption-event-written-to-any-purchase/README.md](../gumroad-consumption-event-written-to-any-purchase/README.md)
(Docker services, mise Ruby 3.4.3, `~/.appmap/bin` on PATH, the db:seed trap), with branch `appmap-head`
at `195a7a961` plus the AppMap config and `gold_traces/` commits, then:

    REPO=/path/to/gumroad ./reproduce.sh              # claim spec on HEAD (fails), fix applied, claim spec (passes)
    REPO=/path/to/gumroad RECORD=1 ./reproduce.sh     # plus the fix traces, stability check, tree and compare
    REPO=/path/to/gumroad AGENT=0 ./reproduce.sh      # same result with the AppMap gem disabled

A quirk of the request spec: `sign_in` right after `host!` in a fresh process raised
`Warden::NotAuthenticated` on this rig, so `put_sections` issues a `GET /` first (one extra request
at the top of each recording).

## Evidence

    files/evidence/head-traces/     sanitized HEAD recordings: the two failing probes, the reorder, and the API route's
                                    "refuses a section that belongs to another product" for comparison
    files/evidence/claim-on-head.txt, claim-on-fix-noagent.txt, gold-update-fix.txt, gold-check-fix.txt
    files/evidence/fix-tree.txt     tree of the three fix traces
    files/evidence/compare-head-fix.log
    files/fix/                      fix.patch, the patched controller, the claim spec, the manifest and the fix baselines

Recordings were sanitized with `appmap sanitize`, then the array-valued `set-cookie` headers that the
sanitizer leaves in place (getappmap/appmap-js#2404) were redacted with `files/redact_cookies.py`. The
remaining `_gumroad_guid` values are random per-test identifiers, not credentials. The AppMap MCP tools
were not available in the session that produced this case, so the recordings were read with
`files/fixtree.py` after `appmap index`; the one thing the index could not import ("Too few parameter
values were provided" on the reorder recording's query db) did not affect the tree reading.
