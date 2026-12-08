# Gumroad: once a live product reuses a deleted product's URL, the public API answers for the deleted product

<!-- cover:start -->
## At a glance

PR 8162 let a live product reuse a deleted product's URL. The public API still looks the slug up among all products, deleted ones included, so `GET` and `PUT /api/v2/products/<slug>` act on the deleted product: a rename returns success and changes nothing the seller can see. **Web requests, SQL, data integrity.** Novel, introduced by HEAD; chain complete with a local fix.

![What goes wrong](diagrams/issue-flow.svg)

## What the recordings show

Every call, query and exception below is from the AppMap recordings committed in this folder. The boxes quote the source line behind each step. Drawn with the `appmap-diagram` skill from getappmap/skills; the notes behind them are in [`diagrams/`](diagrams/), so they can be drawn again.

**With the bug** (HEAD `9d933df8b`, PR 8162): the slug resolves to the deleted product and the rename is written to it.

![sequence-head](diagrams/sequence-head.png)

**With the fix** (local branch): the lookup excludes deleted products and matches the custom permalink, so the live product is renamed.

![sequence-fix](diagrams/sequence-fix.png)

## Reproduce it

```sh
./reproduce.sh            # rebuild both commits and compare the committed recordings
RECORD=1 ./reproduce.sh   # also re-run the tests and re-record
```

Full requirements and steps: [Reproduce](#reproduce).

---
<!-- cover:end -->

track          novel (introduced by HEAD), chain complete (REVIEW, tracker search, CLAIM, local fix, fix trace): the
                   collision this needs is refused on BASE, legal on HEAD, and not reported or fixed upstream when checked
    upstream       antiwork/gumroad
    what it is     Creator commerce platform. Every product has a generated `unique_permalink` and may set a
                   `custom_permalink`; both serve as the storefront URL. PR 8162 lets a product take a deleted product's
                   URL as its custom permalink
    BASE           3f67d3783   main before pull request 8162
    HEAD           9d933df8b   main after pull request 8162 (3 Oct 2026 20:59 UTC)
    finding        `GET /api/v2/products/<slug>` and `PUT /api/v2/products/<slug>`, with `<slug>` the URL a live product
                   now holds as its custom permalink and a deleted product still holds as its unique permalink, resolve
                   to the deleted product: the GET returns it, the PUT renames it and answers `success: true`, and the
                   live product is untouched
    severity       medium: a seller or a seller's integration (Zapier-style tools, the store agent) addressing products
                   by URL through the public API reads and writes the wrong record silently; there is no 4xx, and the
                   same resolver serves every `products/:id/...` route (variants, offer codes, custom fields,
                   subscribers, thumbnails, reviews)
    kind           two resolvers for one identifier; the PR taught the storefront's (`Link.fetch_leniently`, visible rows
                   by unique or custom permalink) about the new collision and left the API's
                   (`Api::V2::BaseController#fetch_product`, raw `find_by(unique_permalink:)`) as it was
    descends from  the blind review of pull request 8162
    queue          recent merged Gumroad PRs, 6 Oct 2026

The review is in [REVIEW.md](REVIEW.md). `covers` showed no gold trace reaching the API product lookup
with a reused slug, so a request spec with three examples was added for it: lookup by external id (the
legitimate path, unchanged), GET by the reused slug, PUT by the reused slug. The HEAD recordings of the
two slug examples both read `SELECT links.* ... WHERE user_id = ? AND unique_permalink = ? LIMIT ?` with no
`deleted_at` term and no `custom_permalink` alternative, then `Api::V2::LinksController#show -> 200` with
the deleted product, or `UPDATE links SET name = ? ... WHERE id = <deleted>` `-> 200`.

Introduced, not latent: on BASE the spec cannot even be set up, `update!(custom_permalink: "oldcourse")`
is refused with "Custom permalink is already used by another one of your products"
(`files/evidence/probe-on-base.txt`). The API code is identical on both sides; the PR made the state it
mishandles reachable.

## Is it known upstream

Checked 6 Oct 2026 19:18 UTC, review committed 6 Oct 2026 19:30 UTC (`65dbe7f25` in the rig).
antiwork/gumroad has issues disabled, so the tracker is the pull request list (open and closed).
Searches: "unique_permalink deleted product API", "fetch_product visible", "API product deleted
permalink", "products/:id deleted", "find_by unique_permalink visible", "custom permalink reuse".
Results: 8162 itself (merged 3 Oct 2026), 7111 (comps permalink), 6944 (UTM links), 6814 (redirect
repointing); none is about the API resolving a reused slug. On `origin/main` at `195a7a961` (6 Oct)
`fetch_product` is unchanged. Not reported, not fixed: novel. If a report turns up with a date before
6 Oct 2026, this becomes `reported` and the date goes here.

## What is done and what remains

The chain is complete; nothing remains for this case.

| step | where |
| --- | --- |
| REVIEW, written from the recordings | `REVIEW.md`, committed `65dbe7f25` in the rig (6 Oct 2026 19:30 UTC) |
| dated tracker search | "Is it known upstream" above |
| CLAIM, quoting the review | `CLAIM.md` (`38023c5c8`); the assertion is `files/fix/spec/gold_traces/api_product_by_reused_permalink_gold_trace_spec.rb` |
| local fix | `files/fix/fix.patch`: `fetch_product` tries external id, then a visible product by unique or custom permalink (`by_general_permalink`, oldest first, as the storefront does), then the old raw lookup; branch `appmap-fix-8162` = HEAD + `ab59afbc7` |
| fix trace | `files/fix/gold_traces/baseline/appmaps/rspec/` (sanitized, cookies redacted), stable across two recordings, compared against HEAD in `files/evidence/compare-head-fix.log` |

Expected on HEAD: `Expected "<deleted id>" to eq "<live id>"`, `Expected "Old course" to eq "New course"`,
`Expected "New course" to eq "Renamed course"`, `Expected "Renamed course" to eq "Old course"`
(`files/evidence/claim-on-head.txt`). Expected on the fix: `3 examples, 0 failures` (`claim-on-fix-noagent.txt`);
`fix-tree.txt` shows the second read as `... deleted_at IS ? AND (unique_permalink = ? OR custom_permalink = ?)`
on both slug examples and the `UPDATE links` landing on the live row; the compare says `0 changed, 2 new`
(the external-id trace is byte-for-byte the HEAD baseline, the two slug traces exist only on the fix side
because they fail on HEAD and were not blessed there). The 176 examples of the API `show`, `update`,
`destroy`, `disable`, `enable` groups in `spec/controllers/api/v2/links_controller_spec.rb` still pass
on the fix (`api-links-spec-on-fix.txt`).

Nothing is sent upstream; the fix branch exists only to show what the trace looks like once the
cause is removed.

## Reproduce

Rig Gumroad as in [../gumroad-consumption-event-written-to-any-purchase/README.md](../gumroad-consumption-event-written-to-any-purchase/README.md)
(Docker services, mise Ruby 3.4.3, `~/.appmap/bin` on PATH, the db:seed trap, `bin/vite build --mode test`
once per worktree), with branch `appmap-head-8162` at `9d933df8b` plus the AppMap config and `gold_traces/`
commits, then:

    REPO=/path/to/gumroad ./reproduce.sh              # claim spec on HEAD (fails), fix applied, claim spec (passes)
    REPO=/path/to/gumroad BASE=1 ./reproduce.sh       # first shows the collision is refused on BASE
    REPO=/path/to/gumroad RECORD=1 ./reproduce.sh     # plus the fix traces, stability check, tree and compare
    REPO=/path/to/gumroad AGENT=0 ./reproduce.sh      # same result with the AppMap gem disabled

## Evidence

    files/evidence/head-traces/     sanitized HEAD recordings of the three examples
    files/evidence/probe-on-base.txt, claim-on-head.txt, claim-on-fix-noagent.txt, api-links-spec-on-fix.txt
    files/evidence/gold-update-head.txt, gold-update-fix.txt, gold-check-fix.txt, compare-head-fix.log
    files/evidence/fix-tree.txt     tree of the three fix traces
    files/fix/                      fix.patch, the patched controller, the claim spec, the manifest and the fix baselines

Recordings were sanitized with `appmap sanitize`, then the array-valued `set-cookie` headers that the
sanitizer leaves in place (getappmap/appmap-js#2404) were redacted with `files/redact_cookies.py`. The
AppMap MCP tools were not available in the session that produced this case, so the recordings were read
with `files/fixtree.py` after `appmap index`.
