# Claim

The review is [REVIEW.md](REVIEW.md), committed in the Gumroad rig as
`eb181dbc806da2d17560ea7c10cf720e98474047` on 6 Oct 2026 19:08 UTC (branch `appmap-8192-head`,
`gold_traces/review/REVIEW-8192-sections.md`). That date is the claim's date. This file quotes the
review and states the assertion. It does not restate the cause.

## What the review said

> The product editor's section route accepts section ids that are not the product's own, including
> ids that do not decode, stores them (a foreign id, or `null`) in `links.json_data.sections`, and
> then hard-deletes every section the product did have, because the delete is "everything not in
> the submitted list" and the submitted list was never validated.

> The same checks the PR gave the API route: refuse an id that does not decode, read the product's
> own section ids inside the transaction and refuse any id outside that set, before the write and
> the delete.

## The assertion

`spec/gold_traces/product_sections_dashboard_gold_trace_spec.rb`, a plain request spec, three
examples: the legitimate reorder (gold trace, must stay green) and the two findings:

    it "does not take another seller's section id and does not drop the product's own sections" do
      put_sections([@foreign.external_id])

      expect(@product.reload.sections).not_to include(@foreign.id)
      expect(@product.seller_profile_sections.count).to eq(2)
      expect(@foreign.reload).to be_present
    end

    it "ignores a section id that does not decode instead of deleting every section" do
      put_sections(["not-a-section-id"])

      expect(@product.reload.sections).not_to include(nil)
      expect(@product.seller_profile_sections.count).to eq(2)
    end

On HEAD both fail: `Expected [<foreign id>] not to include <foreign id>` / `Expected [nil] not to
include nil`, and `Expected 0 to eq 2` for the product's own sections. On the local fix all three
pass and the fix trace shows the request stopping at 422 after `SELECT seller_profile_sections.id
... WHERE product_id = ?`, with no `UPDATE links` and no `DELETE`.
