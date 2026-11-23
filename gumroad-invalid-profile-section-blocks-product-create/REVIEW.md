# Gumroad: product creation with a stale profile section, from the runtime behavior

**Verdict: on both base and head, a seller whose products section holds a `default_product_sort`
value the current schema refuses cannot create a product. `POST /api/v2/products` answers
`success: false` with the schema's message, the UI create answers 302 back to `/products/new`, and
no `links` row survives. The recording shows the create `INSERT INTO links`, then
`Link#add_to_profile_sections` → `SellerProfileProductsSection#shown_products=` → the validation
failure, then the rollback. With the section repaired the same request creates the product. PR 7889
and 7892 fixed the delete side of this pair (`Link#delete!` now saves sections with `validate:
false`) and left the create side.** ⚫ latent on both sides.

| | |
| --- | --- |
| Reviewed with | [antiwork/gumroad#7889](https://github.com/antiwork/gumroad/pull/7889) and [#7892](https://github.com/antiwork/gumroad/pull/7892), base `63561f5c4`, head `eb57d3de6` |
| Recorded on | 2026-09-23, both sides, agent on and off |
| Recorded | Real `POST /api/v2/products` with a Doorkeeper token, real `POST /links` as the signed-in seller, the section repaired by hand, then the API create again |

## What the recording shows

Scenario C, identical on both sides (`files/evidence/probe-appmap-*`):

    POST /api/v2/products
        INSERT INTO links (...)
        SellerProfileProductsSection#add_new_products
        SellerProfileProductsSection#shown_products=
        (validation fails: default_product_sort "obsolete")   -> rollback
    -> 200 success=false
    POST /links (UI)                                            -> 302 /products/new, no row
    UPDATE seller_profile_sections SET json_data = ?            (repair)
    POST /api/v2/products
        INSERT INTO links (...)
        SellerProfileProductsSection#shown_products=
        UPDATE seller_profile_sections SET updated_at = ?, json_data = ?
    -> 200 success=true

## Why it matters

The message names a field of the section, not of the product, and the seller has no product-side
action that clears it. The stale value is one an earlier schema accepted (PR 586, July 2025, reverted a clean-up of
old profile schemas, which suggests such rows exist in production), which is the same population 7889's description
describes for closure.

## What would close it

`add_to_profile_sections` saving the section without revalidating the whole JSON, as 7892 did for
the delete side, or a migration rewriting stale `default_product_sort` values. The fix trace is
still to be made (README, "What remains").
