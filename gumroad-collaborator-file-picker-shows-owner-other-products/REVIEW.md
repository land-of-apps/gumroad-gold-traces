# Gumroad PR #7780, reviewed from its runtime behavior

**Verdict: the PR closes a latent defect that was live on base. On base, a collaborator who opens
the editor of the one product they were invited to is handed, in the page's own props, the
owner's alive files from every other product the owner sells: display names and download URLs
of files the collaborator has no access to. The recording shows the collaborator's
`GET /products/:id/edit` answer 200 with `["OWNER-PRIVATE-ledger.pdf", "shared-chapter.pdf"]`,
the first from a product the collaborator is not on. At the same time the picker's lazy refresh,
`GET /internal/products/:id/existing_product_files`, answers that collaborator 404, because it
tested ownership where the page tested access. On head both routes answer the collaborator with
`["shared-chapter.pdf"]` only, and the presenter's outer query carries `WHERE link_id = ?`.
Owner, stranger and a collaborator on another product behave the same on both sides.** ⚫→✅
on the one finding, no 🔴.

| | |
| --- | --- |
| Upstream | [antiwork/gumroad#7780](https://github.com/antiwork/gumroad/pull/7780) "Scope a collaborator's existing-files picker to the product they edit", squash-merged 2026-09-18 08:37 EDT as `40b085c16` |
| Base (2026-09-18 07:38 EDT) | `7035b28e6`, main before the PR (its parent commit) |
| Head (2026-09-18 08:37 EDT) | `40b085c167765ddccffbea09c05e284695cc5aff`, main after the PR |
| Recorded on | 2026-09-22, both revisions on the same machine, same MySQL 8, Redis, Elasticsearch and MinIO containers, same agent, plus one base run with the agent disabled |
| Diff | 2 production files: `Api::Internal::ExistingProductFilesController#index` (access check `product_accessible_by_current_user?` instead of `@product.user != current_seller`, presenter given `pundit_user`) and `ProductPresenter` (`collaborator_editing?`, `existing_files` adds `where(link: product)` for a collaborator). Plus presenter and controller specs |
| Stack | Ruby 3.4.3, Rails, Inertia, MySQL 8 in Docker, rspec request specs, AppMap Ruby agent 1.1.1, AppMap CLI 3.203.0 |
| Recorded | Real `GET /products/:id/edit` with the `X-Inertia` header (the props as JSON) and real `GET /internal/products/:id/existing_product_files.json`, through routing, Devise sign-in, `LinkPolicy`, the presenter and the `product_files` queries. No stubs |

## The finding in one paragraph

An owner has two products, `Shared product` with the file `shared-chapter.pdf` and `Owner private
product` with the file `OWNER-PRIVATE-ledger.pdf`. A collaborator is created on `Shared product`
only (`create(:collaborator, seller: owner, products: [product])`, invitation accepted). Signed in
as the collaborator, the probe requests the editor of `Shared product` as the browser does. On both
sides the request runs `LinksController#edit → LinkPolicy#edit? → update? → User#collaborator_for?`
(true) `→ ProductPresenter#edit_props → existing_files → User#alive_product_files_preferred_for_product`.
On base that method's query is the owner's whole alive library, `links.user_id = ? ... UNION ...
link_id = ?`, grouped by URL, and the props list both files, 200. On head the presenter first asks
`collaborator_editing?` (`pundit_user.seller != user`, true here) and appends `WHERE
product_files.link_id = ?` to the same query, and the props list the one file. Second request, the
picker's own endpoint: on base `ExistingProductFilesController#index` raises `RoutingError` (404)
for the collaborator straight after the before_action, since it compared the product's owner with
`current_seller`, which for a collaborator is themselves. On head it calls
`product_accessible_by_current_user? → collaborator_for?`, passes, and answers the same one file.

Severity: medium. Each `existing_files` entry is the file's `as_json(existing_product_file: true)`,
which carries the display name, the S3 URL, size, type and the product it is attached to. The
collaborator relation is deliberately narrow (`collaborator_for?` is per product), and base widened
it to the owner's catalogue on a page the collaborator is entitled to load. The audience is limited
to accepted collaborators, which is why this is medium and not high. No write happens on the path.

## The evidence

The probe fails on base and passes on head (`files/{base,head}/gold_traces/evidence/probe.log`):

```
BASE  probe collaborator edit page: {status: 200, files: ["OWNER-PRIVATE-ledger.pdf", "shared-chapter.pdf"]}
      probe collaborator picker fetch: {status: 404, files: nil}
      probe controls: {owner: {status: 200, files: ["OWNER-PRIVATE-ledger.pdf", "shared-chapter.pdf"]},
                       collaborator_on_other_product: 404, stranger: 404}
      3 examples, 2 failures
HEAD  probe collaborator edit page: {status: 200, files: ["shared-chapter.pdf"]}
      probe collaborator picker fetch: {status: 200, files: ["shared-chapter.pdf"]}
      probe controls: {owner: {status: 200, files: ["OWNER-PRIVATE-ledger.pdf", "shared-chapter.pdf"]},
                       collaborator_on_other_product: 404, stranger: 404}
      3 examples, 0 failures
```

Each line is logged from the response before the assertions run, so a failing assertion does not
erase it.

The request path from the recordings (`files/evidence/{base,head}-tree.txt`, from `files/tree.py`):

    BASE  HTTP GET /products/{id}/edit
            LinksController#edit
              LinkPolicy#edit? -> update? -> User#collaborator_for?      true, the page is allowed
              ProductPresenter#edit_props
                ProductPresenter#existing_files
                  User#alive_product_files_preferred_for_product
                  SQL SELECT product_files.* FROM ( ... links.user_id = ? ... UNION ... link_id = ? )
                      AS product_files GROUP BY url ORDER BY id DESC        the owner's whole library
            -> 200
          HTTP GET /internal/products/{product_id}/existing_product_files
            Api::Internal::ExistingProductFilesController#index
              !! ActionController::RoutingError                           owner != current_seller
            -> 404

    HEAD  HTTP GET /products/{id}/edit
            LinksController#edit
              LinkPolicy#edit? -> update? -> User#collaborator_for?
              ProductPresenter#edit_props
                ProductPresenter#existing_files
                  User#alive_product_files_preferred_for_product
                  ProductPresenter#collaborator_editing?                   true
                  SQL SELECT product_files.* FROM ( ... ) AS product_files
                      WHERE product_files.link_id = ? GROUP BY url ...     this product only
            -> 200
          HTTP GET /internal/products/{product_id}/existing_product_files
            Api::Internal::ExistingProductFilesController#index
              ApplicationController#product_accessible_by_current_user? -> User#collaborator_for?
              ProductPresenter#existing_files -> collaborator_editing? -> the same narrowed SQL
            -> 200

The two outer queries, in full, are in `files/evidence/existing-files-outer-sql.txt`. They are
identical up to the `WHERE product_files.link_id = ?` head adds.

The same probe with the agent disabled (`APPMAP=false`) on base: `3 examples, 2 failures`, the
same logged state, no recording written (`files/evidence/base-noagent-probe.log`). The base failures
are assertions on the response body, not on a trace.

## Intended, confirmed by a recording ✅

- A collaborator's editor lists only the edited product's files, in the initial props and from the
  picker endpoint, and the two now agree (base gave the page the whole library and the endpoint
  nothing).
- The picker endpoint admits a collaborator on the product through the same predicate the page
  uses, `product_accessible_by_current_user?`, and still refuses a collaborator on another of the
  owner's products and a stranger, 404 before the presenter on both sides.
- The owner keeps the whole library: `collaborator_editing?` is false when `pundit_user.seller` is
  the owner, and the outer query is unchanged for them.

## Unintended 🔴

None. The two recordings are identical up to the calls and the WHERE clause the diff adds.

## Seen but not claimed

- On head the collaborator's narrowed list still goes through `alive_product_files_preferred_for_product`,
  which builds the owner-wide UNION and then filters it to one product. Correct result, one query
  wider than it needs to be. Not a behavior difference.
- A team member of the owner (a role on the owner's account) reaches the editor with
  `current_seller` equal to the owner, so `collaborator_editing?` is false and they see the whole
  library. That is what the PR says it wants and is not exercised here.
- Attaching a file is done by URL in the save payload, and nothing on either side checks that a
  URL belongs to the current seller. That is how uploads work (the client uploads to S3 and posts
  the URL), so it is not a finding. It is why the leak mattered: the picker was the one place a
  collaborator learned the URLs of files they could not otherwise name.

## Security

The change replaces one access check with a stricter and broader one on the internal endpoint
(ownership by `current_seller` becomes owner or collaborator, checked per product) and adds a
data-scoping clause in the presenter that is keyed on the same `pundit_user`. The recordings
show both fire for the collaborator and neither fires for the owner. `LinkPolicy#edit?` runs
unchanged on both sides.

## Coverage and limits

- Two gold traces (the license-key lookup request and the ordinary refund under frozen time), both
  stable across two recordings on both revisions (`Checked 2 trace(s): suitable and stable`).
  The compare between the revisions reports `Traces: 0 changed, 0 new, 0 removed. SQL: 0 new
  queries, 0 removed. API: no breaking change.` `covers --name` for `ProductPresenter#existing_files`,
  `ExistingProductFilesController`, `collaborator_for?` and `LinksController#edit`: `No baseline
  runs a code object matching` each. The changed code is reached by no ordinary gold trace, so the
  probe is the gold trace for this area.
- One owner with two products, one file each, one collaborator with `apply_to_all_products` false
  and one product. The `group(:url)` deduplication path (the same URL on two products) is not
  exercised.
- The edit page is read as Inertia props (`X-Inertia: true`), not rendered HTML, which is how the
  browser refreshes it. The picker component itself is not run.
- The request helper on this host does not carry the session cookie between requests, so the
  probe signs in before each request. Both routes are GETs, so no CSRF handling was needed.
- The head baseline files under `files/head/gold_traces/baseline` have the same behavioral digest
  as base's.

## Reproduce

`reproduce.sh` in this directory: lays the recording setup, manifest, baseline and probe onto
both commits in a local clone, runs the probe on each (with `RECORD=1`, re-records the gold
traces and runs `covers`), prints the logged state and the request trees, and compares the
committed gold traces between the sides. `AGENT=0` runs the probe with the agent disabled.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
