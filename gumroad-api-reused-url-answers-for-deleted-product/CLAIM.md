# CLAIM: the public API answers for the deleted product on a reused URL

Claim date: the REVIEW commit, 65dbe7f25 (2026-10-06T19:32:52+00:00). This file quotes it rather than restating the cause.

From gold_traces/review/REVIEW-8162-api-lookup.md at that commit:

> Once #8162 lets a live product take a deleted product's `unique_permalink` as its
> `custom_permalink`, the public API `GET /api/v2/products/<slug>` and `PUT /api/v2/products/<slug>`
> answer for the deleted product, not the live one that now owns the URL. A rename through the
> API lands on the deleted row and returns `success: true`; the live product is untouched.

## Committed prediction

A fix confined to how the API resolves `products/:id` (visible products, unique or custom
permalink, as the storefront already does) will make these two examples of
spec/gold_traces/api_product_by_reused_permalink_gold_trace_spec.rb pass on HEAD without
changing the third, and the fix trace will show the `links` read carrying a `deleted_at IS NULL`
term and a `custom_permalink` alternative, with the UPDATE landing on the live row:

- shows the live product for its own custom permalink
- updates the live product, not the deleted one, by that permalink

On HEAD before the fix both fail (deleted product returned, deleted product renamed).
