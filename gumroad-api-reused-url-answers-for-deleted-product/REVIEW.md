# REVIEW: PR 8162, the public API resolves a reused URL to the deleted product

Revisions: BASE 3f67d3783 (parent of the merge), HEAD 9d933df8b (merge of #8162,
"Let a product reuse a deleted product's URL as its custom permalink").
Read from the sanitized HEAD recordings of `spec/gold_traces/api_product_by_reused_permalink_gold_trace_spec.rb`
(gold_traces entries `api-product-by-reused-permalink*`), written before any fix.

## Finding

Once #8162 lets a live product take a deleted product's `unique_permalink` as its
`custom_permalink`, the public API `GET /api/v2/products/<slug>` and `PUT /api/v2/products/<slug>`
answer for the deleted product, not the live one that now owns the URL. A rename through the
API lands on the deleted row and returns `success: true`; the live product is untouched.

## What the traces show (HEAD)

`GET /api/v2/products/oldcourse`, `oldcourse` being the live product's custom permalink and the
deleted product's unique permalink:

    SQL SELECT `links`.* FROM `links` WHERE `links`.`user_id` = ? AND `links`.`id` IS ? LIMIT ?
    SQL SELECT `links`.* FROM `links` WHERE `links`.`user_id` = ? AND `links`.`unique_permalink` = ? LIMIT ?
    Api::V2::LinksController#show -> 200

The second read has no `deleted_at IS NULL` term and no `custom_permalink` alternative, so the
row it returns is the deleted product. `PUT` performs the same two reads, then

    SQL UPDATE `links` SET `links`.`name` = ?, `links`.`updated_at` = ? WHERE `links`.`id` = ?   (the deleted row)
    -> 200

The storefront and editor paths resolve the same slug through `Link.fetch_leniently`, which
reads `visible` rows by unique *or* custom permalink and finds the live product; the API's
`Api::V2::BaseController#fetch_product` never did (external id, then `find_by(unique_permalink:)`).

## Classification

- BASE: not reached. `update!(custom_permalink: "oldcourse")` is refused ("Custom permalink is
  already used by another one of your products"); the collision cannot exist.
- HEAD: the probe fails (deleted product returned and renamed). **Introduced by the PR**: the PR
  made the collision legal everywhere and taught the seller-facing resolver about it, not the API.

## Tracker search (2026-10-06 19:18 UTC, antiwork/gumroad PRs and issues, open and closed)

Phrases: "unique_permalink deleted product API", "fetch_product visible", "API product deleted
permalink", "products/:id deleted", "find_by unique_permalink visible", "custom permalink reuse".
Only #8162 itself (merged 2026-10-03) and unrelated API PRs (#7111 comps, #6944 UTM links,
#6814 redirect repointing). Nothing reports the API resolving a reused slug to the deleted product.
Review date for the novelty comparison: the commit date of this file.
