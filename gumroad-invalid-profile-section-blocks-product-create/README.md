# Gumroad: a stale profile section stops the seller creating any product

<!-- cover:start -->
## At a glance

A seller whose products section holds a sort value the current schema refuses cannot create any product: the API answers success: false and the UI bounces back to the form. PRs 7889 and 7892 fixed the delete side of this and left the create side. **Resiliency, SQL, web requests.** Novel, latent on both commits.

![What goes wrong](diagrams/issue-flow.svg)

## What the recordings show

Every call, query and exception below is from the AppMap recordings committed in this folder. The boxes quote the source line behind each step. Drawn with the `appmap-diagram` skill from getappmap/skills; the notes behind them are in [`diagrams/`](diagrams/), so they can be drawn again.

**Before** (BASE `63561f5c4`): the insert succeeds, the section save fails validation, and the create rolls back.

![sequence-base](diagrams/sequence-base.png)

**After** (HEAD `eb57d3de6`): identical. The PRs fixed deletion only.

![sequence-head](diagrams/sequence-head.png)

## Reproduce it

```sh
./reproduce.sh            # rebuild both commits and compare the committed recordings
RECORD=1 ./reproduce.sh   # also re-run the tests and re-record
```

---
<!-- cover:end -->

track          novel (latent): the probe fails on BASE and on HEAD, the defect was not reported or
                   fixed upstream when checked (see "Is it known upstream")
    upstream       antiwork/gumroad
    what it is     Creator commerce platform; a seller's profile is built from `seller_profile_sections`
                   rows whose JSON is validated against a schema, and every new product is appended
                   to the sections that opt in (`add_new_products`)
    BASE           63561f5c4   main before pull request 7889
    HEAD           eb57d3de6   main after pull requests 7889 and 7892 (22 Sep 2026)
    finding        a seller whose products section carries a value the current schema refuses
                   (`default_product_sort: "obsolete"`, accepted by an older schema) cannot create a
                   product: `POST /api/v2/products` answers `success: false` with the schema message,
                   the UI `POST /links` redirects back to `/products/new`, no row is created, on both
                   sides. Repairing the section makes the same create succeed
    severity       medium: the seller is locked out of the platform's main action with a message about
                   a field they cannot see, until someone edits the section row
    kind           persistence: an `after_create` callback rewrites a neighbouring row with `update!`,
                   so that row's validity gates the create
    descends from  the blind review of pull request 7889, whose fixed finding is the control
                   [`controls/gumroad-closure-blocked-by-invalid-owned-record`](../controls/gumroad-closure-blocked-by-invalid-owned-record/)
    queue          weekly scan of agent PRs (appmap-rules), gumroad row 7889

The review is in [REVIEW.md](REVIEW.md). PR 7889 and its follow-up 7892 fixed closure for a seller
with a stale section by passing `validate: false` into `Link#delete!`'s section rewrites. The probe
(stage 5, scenario C) asked whether the same stale section blocks anything else and found the
mirror image on create: `Link#add_to_profile_sections` runs `section.update!(shown_products: ...)`
inside the product's `after_create`, the section fails its schema validation, and the create rolls
back. The PR changed the delete side of that pair and left the create side.

## Is it known upstream

Checked 24 Sep 2026 00:20 UTC, review recorded 23 Sep 2026. antiwork/gumroad has issues disabled,
so the tracker is the pull request list (open and closed). Searches: "default_product_sort",
"profile section invalid product create", "seller_profile_sections validation", "products create
fails json_data", "soft_delete_owned_records". Results that touch the area: 5747 (7 Jul, default
products section on empty profiles), 5576 (25 Jun, strip deleted ids from sections on delete),
7137 (8 Aug, duplicate sections with a product), 7889 and 7892 (22 Sep, closure), 7894 (23 Sep,
"Bound the profile-sections lock wait a product create takes", which wraps `add_to_profile_sections`
in a lock timeout and rescues the timeout only). None is about a stale section refusing a product
create. On `origin/main` at `ff7313a06` (23 Sep 2026 23:54 UTC) `Link#add_to_profile_sections`
still calls `section.update!`. Not reported, not fixed: novel. If a report turns up with a date
before 23 Sep 2026, this becomes `reported` and the date goes here.

## What is done and what remains

Done: the finding, with the probe output on both sides and the recordings that show the rollback
and, after repair, the success. Not done, so this case is a finding and not yet the proof that the
method closes it:

1. CLAIM: a gold-trace assertion that `POST /api/v2/products` succeeds for a seller whose products
   section is stale, and that the new product is listed in it.
2. Fix: on a local branch of HEAD, have `add_to_profile_sections` save the section without
   revalidating unrelated JSON (`save!(validate: false)` as 7892 did on the delete side, or a
   schema migration that rewrites stale `default_product_sort` values).
3. Fix trace: rerun scenario C and the gold traces on the fixed branch, record the created row and
   the compare against HEAD, file them here.

Nothing is sent upstream; the fix branch is local.

## How it was produced

The rig, gold traces, coverage additions and compare are the control's (stages 0 to 4 in its
README). Stage 5, scenario C of
`controls/gumroad-closure-blocked-by-invalid-owned-record/files/head/spec/gold_traces/account_closure_owned_records_probe_spec.rb`,
identical output on BASE and HEAD, agent on and off:

    API create: 200 success=false message="The property '#/default_product_sort' value \"obsolete\" did not match one of the following values: page_layout, newest, highest_rated, most_reviewed, price_asc, price_desc"
    UI create: 302 location="/products/new" alert=nil
    products created: 0
    API create with the section repaired: 200 success=true created=1

## What is in this folder

    README.md, REVIEW.md
    files/evidence/probe-appmap-head    scenario C recording on HEAD, sanitized
    files/evidence/probe-appmap-base    scenario C recording on BASE, sanitized
