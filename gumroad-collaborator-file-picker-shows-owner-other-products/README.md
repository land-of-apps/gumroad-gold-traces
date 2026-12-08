# Gumroad: a collaborator's product editor lists the owner's files from every other product

<!-- cover:start -->
## At a glance

A collaborator invited to one product, opening its editor, was sent the owner's files from every other product: names and download URLs of files they had no access to. PR 7780 scoped the list to the edited product. **Access control, data exposure, SQL, web requests.** Control: found blind on BASE; HEAD is the fix.

![What goes wrong](diagrams/issue-flow.svg)

## What the recordings show

Every call, query and exception below is from the AppMap recordings committed in this folder. The boxes quote the source line behind each step. Drawn with the `appmap-diagram` skill from getappmap/skills; the notes behind them are in [`diagrams/`](diagrams/), so they can be drawn again.

**Before the fix** (BASE `7035b28e6`): the editor's file list is the owner's whole library.

![sequence-base](diagrams/sequence-base.png)

**After the fix** (HEAD `40b085c16`, PR 7780): `collaborator_editing?` adds `WHERE link_id = ?`, so only the edited product's file is listed.

![sequence-head](diagrams/sequence-head.png)

## Reproduce it

```sh
./reproduce.sh            # rebuild both commits and compare the committed recordings
RECORD=1 ./reproduce.sh   # also re-run the tests and re-record
```

Full requirements and steps: [Reproduce the review](#reproduce-the-review).

---
<!-- cover:end -->

track          control, known defect, HEAD is the fix; the review found it blind on BASE
    upstream       antiwork/gumroad
    what it is     Creator commerce platform: products, purchases, payouts, collaborators who edit a
                   seller's product and share its revenue
    stack          Ruby 3.4, Rails, Inertia, MySQL 8, Redis, Elasticsearch, MinIO (all in Docker), rspec
                   with FactoryBot
    BASE           7035b28e6   main before the change (committed 2026-09-18 07:38 EDT)
    HEAD           40b085c16   main after the change, the squash merge of pull request 7780 (2026-09-18 08:37 EDT)
    bug documented pull request 7780 "Scope a collaborator's existing-files picker to the product they edit",
                   an agent-authored PR
    bug fixed      18 Sep 2026, pull request 7780: the presenter narrows the list to the edited product when
                   the viewer is a collaborator, and the picker endpoint admits collaborators
    kind           data exposure across an authorization boundary: a per-product grant read as a per-owner
                   grant on one page, and the sibling endpoint refusing the same grant outright
    queue          weekly scan of agent PRs (appmap-rules), gumroad row 7780, known-bug track

The review of HEAD against BASE is in [REVIEW.md](REVIEW.md), written as the review the pull
request would have received before merge. This README records how it was produced, one section
per stage of the [protocol](../PROTOCOL.md). The defect is present on BASE and gone on HEAD. It is
the third Gumroad case and reuses the rig from the first (7861): the same `appmap.yml`, manifest
and two gold traces, cherry-picked onto both commits.

## What the application does

A seller's product editor (`GET /products/:id/edit`, `LinksController#edit`, an Inertia page) is
built by `ProductPresenter#edit_props`, which includes `existing_files`: the files the seller may
attach to this product from what they already uploaded. `User#alive_product_files_preferred_for_product`
answers that with the owner's alive files across all their products, grouped by URL, this product's
own version preferred. The content tab refreshes the list from
`GET /internal/products/:id/existing_product_files` (`Api::Internal::ExistingProductFilesController`).
A collaborator is another Gumroad user the seller invites onto specific products. `LinkPolicy#edit?`
admits them through `User#collaborator_for?(product)`, a per-product membership query, and when they
edit, `current_seller` is themselves, not the owner.

## Stage 0: prerequisites, before AppMap

Held from the 7861 case on the same machine: `bundle install`, `npm install`, Vite build,
`RAILS_ENV=test bin/rails db:prepare` against MySQL in Docker. The project's own request specs
green against the real database. `bin/rails s` answering `GET /` 200. The recorded request specs
free of `webmock`, `stub_request` and `allow(`. AppMap CLI 3.203.0 and the `appmap` gem 1.1.1.
One environment fault met in this case, not a finding: fresh worktrees had no test-mode Vite
manifest, and the refund gold trace failed with `Vite Ruby can't find entrypoints/email.ts in the
manifests` until `RAILS_ENV=test bin/vite build --mode=test` was run in each. `reproduce.sh` builds
in test mode for that reason.

## Stage 1: where the change is

Two production files. The controller's `index` replaces `e404 if @product.user != current_seller`
with `e404 unless product_accessible_by_current_user?(@product)` (owner or collaborator, per product)
and passes `pundit_user:` to the presenter. The presenter gains `collaborator_editing?`
(`pundit_user.present? && pundit_user.seller != user`) and `existing_files` adds
`scope.where(link: product)` when it is true. The conditions that matter: an owner with a second
product carrying a file the collaborator has no grant to, a collaborator on the first product only,
and the two routes the picker is fed from. That chose BASE and HEAD and the probe's three scenarios,
and was used again only at stage 6 to judge the result.

## Stage 2: the baseline on BASE

`appmap.yml`, `gold_traces/manifest.yaml` and the two gold traces (license-key lookup request,
frozen-time refund) are the 7861 rig, cherry-picked. `check --record` on BASE: `Checked 2
trace(s): suitable and stable across two recordings.` `update` seeded both.

## Stage 3: apply the change

A worktree at HEAD with the same commits cherry-picked. `check --record`: `Checked 2 trace(s):
suitable and stable across two recordings.` `update` seeded both.

## Stage 4: review the drift and the coverage

`review.mjs compare` between the two baseline commits: `Traces: 0 changed, 0 new, 0 removed.
SQL: 0 new queries, 0 removed. API: no breaking change.` `covers --name` for
`ProductPresenter#existing_files`, `ExistingProductFilesController`, `collaborator_for?` and
`LinksController#edit`: `No baseline runs a code object matching` each
(`files/evidence/gold-traces-covers.log`). Nothing ordinary reaches the changed code, so the probe
is the gold trace for it.

## Stage 5: go deep on that area, on both branches

`files/base/spec/gold_traces/existing_files_picker_probe_spec.rb` (identical on HEAD), a request
spec with three examples: (1) the collaborator loads the editor of the shared product as Inertia
props and the `existing_files` names are read. (2) the collaborator calls the picker endpoint for
the same product. (3) controls: the owner calls the endpoint, the collaborator calls it for the
owner's other product, a stranger calls it for the shared product. Each example logs the status
and file names before asserting. Two corrections to reach the code, none to the project: the
`X-Inertia-Version` header made Inertia answer 409 (asset version mismatch) and was dropped, and
the sign-in is repeated before each request because the test host does not return the session
cookie (as in the earlier Gumroad cases).

BASE: `3 examples, 2 failures`, edit page `["OWNER-PRIVATE-ledger.pdf", "shared-chapter.pdf"]`,
picker fetch 404. HEAD: `3 examples, 0 failures`, both routes `["shared-chapter.pdf"]`. Controls
identical on both sides: owner both files, collaborator on the other product 404, stranger 404.

## Stage 6: compare and review

The recordings (`files/evidence/{base,head}-tree.txt`) share the route, `LinkPolicy` and
`collaborator_for?` for the edit page and differ where the diff says: HEAD calls
`ProductPresenter#collaborator_editing?` and the outer `product_files` query gains `WHERE
product_files.link_id = ?` (`files/evidence/existing-files-outer-sql.txt`). On the endpoint BASE
raises `RoutingError` inside `index` before the presenter, and HEAD runs
`product_accessible_by_current_user? → collaborator_for?` and then the same narrowed presenter call.

The review is [REVIEW.md](REVIEW.md). One finding, latent on BASE and fixed by the change, medium.
Intended behavior confirmed. No unintended change. Three observations noted and not filed.

**Which stage made the bug visible.** Stage 4 said nothing reaches the changed code, stage 1 said
the grant is per product and the query is per owner, stage 5 gave the owner a second product with
a file the collaborator should never see and read the collaborator's page. The PR's title says
"picker". The recording says the whole editor page carried the owner's library before the picker
was ever opened.

**Not an artifact of tracing.** The same probe with the agent disabled (`APPMAP=false`) on BASE:
`3 examples, 2 failures`, the same logged state, no recording written
(`files/evidence/base-noagent-probe.log`). The `appmap` gem records in the test environment
whenever `APPMAP` is unset, so leaving it unset is not a control, the variable has to be `false`.

## What the environment could not show

The picker React component is not run, so what the collaborator would have clicked on is inferred
from the props. Attaching a file by posting its URL in a save is not exercised. A team member of
the owner (whose `current_seller` is the owner) is not exercised. One file per product, so the
URL deduplication in `alive_product_files_preferred_for_product` is not exercised.

## Tool limitations met

- A fresh worktree has no test-mode Vite manifest and the refund gold trace fails as if the app were
  broken. Build with `--mode=test` before `check --record`.
- The Ruby agent records with `APPMAP` unset in the test environment. A no-agent control needs
  `APPMAP=false`, or the run leaves recordings and proves nothing about instrumentation.
- The Ruby agent records the request path sanitized (`<v78>`) in `path_info`, and `normalized_path_info`
  keeps the route, which is what `tree.py` prints.
- The sanitized recordings still carry `set-cookie` response headers with the test session. The
  copies here have that header removed.

## What is in this folder

    REVIEW.md                       the AppMap behavioral review, findings first
    reproduce.sh                    lays files/base and files/head onto the two commits, runs the probe on
                                    each, prints the logged state and trees, compares gold traces
                                    (RECORD=1 re-records the baselines, AGENT=0 is the agent-disabled control)
    files/base, files/head          everything added on top of each commit: appmap.yml, the Gemfile, .gitignore,
                                    .gitattributes and CLAUDE.md lines (setup-lines.patch) and the Gemfile.lock
                                    patch, gold_traces (manifest, two baseline recordings), the refund gold spec
                                    and the probe, plus gold_traces/evidence/probe with the three sanitized probe
                                    recordings and gold_traces/evidence/probe.log
    files/evidence/                 request trees of both sides (tree.py), the two outer SQL statements, the
                                    agent-disabled BASE run, the covers output, the gold-trace change report
    files/tree.py                   prints the requests, picker path, product_files queries, writes and exceptions
                                    of a recording

Nothing here is sent to the upstream project. The setup and the probe are added on top of two of
its existing commits in a local clone.

## Reproduce the review

Needs Linux x86_64 with Docker, git, Ruby 3.4.3 with bundler, Node 22, Python 3, the AppMap CLI
and skills under `~/.appmap`, about 6 GB free, and network to github.com, rubygems.org, the npm
registry and Docker Hub. About 20 minutes with `RECORD=1`.

    git clone https://github.com/evlawler/goldtrace-examples
    cd goldtrace-examples/gumroad-collaborator-file-picker-shows-owner-other-products
    RECORD=1 ./reproduce.sh

Expected: BASE `3 examples, 2 failures`, the collaborator's edit page listing
`OWNER-PRIVATE-ledger.pdf` and the picker fetch 404. HEAD `3 examples, 0 failures`, both routes
`["shared-chapter.pdf"]`. Gold traces `0 changed`, and `covers` finding no baseline for the four
names. Then `AGENT=0 ./reproduce.sh` for the same BASE result with the agent disabled.

Repositories, commits and pull request numbers are named. The people who wrote them are not.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
