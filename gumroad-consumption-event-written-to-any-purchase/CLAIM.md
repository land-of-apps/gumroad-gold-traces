# Claim

The review is [REVIEW.md](REVIEW.md), committed as `9ac8b5066d5ad6c4781c44b347744d79289a0052`
on 24 Sep 2026 13:37 UTC. That date is the claim's date. This file quotes the review and states
the assertion. It does not restate the cause.

## What the review said

> on both sides, an anonymous `POST /consumption_analytics` that names another buyer's purchase
> (its external id, the same id that appears in receipt and download links) and any
> `url_redirect_id` at all is accepted with `{"success": true}`, and a `consumption_events` row is
> written against that purchase with the caller's `event_type`, `platform` and `consumed_at`. The
> request runs no query against `url_redirects` and reads no session or token. The row is then read
> by `DisputeEvidence::GenerateAccessActivityLogsService`, so the fabricated access appears in the
> access log Gumroad submits to Stripe when the buyer disputes the charge.

> The purchase a consumption event is written against should be the `url_redirect`'s purchase,
> with a caller-supplied `purchase_id` accepted only when it agrees.

## The assertion

`spec/gold_traces/download_page_writes_gold_trace_spec.rb`, in the same request-spec vocabulary as
the two coverage traces beside it:

    it "refuses a consumption event whose purchase_id is not the url_redirect's purchase" do
      stranger_url_redirect = create(:url_redirect, purchase: create(:purchase, link: @product), link: @product)

      post "/consumption_analytics", params: { event_type: "download", url_redirect_id: stranger_url_redirect.external_id, purchase_id: @purchase.external_id, platform: "web" }, as: :json

      expect(response.parsed_body["success"]).to be(false)
      expect(ConsumptionEvent.where(purchase_id: @purchase.id)).to be_empty
      expect(DisputeEvidence::GenerateAccessActivityLogsService.perform(@purchase)).to be_nil
    end

Its recording must show a `SELECT` on `url_redirects` before any `INSERT`, and no `INSERT INTO
consumption_events`. The recording of the sibling trace, `records a consumption event for the
download page` (the buyer's own url_redirect and purchase), must still show the `INSERT`.

## Result

| revision | outcome |
| --- | --- |
| HEAD `ddba3206d` (e10f290ca plus the coverage traces) | fails: `Expected true to equal false` (`files/evidence/claim-on-head.txt`) |
| fix `c7489f034`, local branch `local-fix/consumption-event-purchase-binding` | passes, blessed (`files/fix/gold_traces/baseline/appmaps/rspec/...refuses...appmap.json`), 7 traces stable (`files/evidence/gold-check-fix.txt`) |

`review.mjs compare --base ddba3206d --head c7489f034` (`files/evidence/compare-fix.log`):

    Traces: 1 changed, 1 new, 0 removed.
      changed  records_a_consumption_event_for_the_download_page
      new      refuses_a_consumption_event_whose_purchase_id_is_not_the_url_redirect_s_purchase
    SQL: 1 new queries, 0 removed.
      SELECT `url_redirects`.* FROM `url_redirects` WHERE `url_redirects`.`id` = ? LIMIT ?

The new query is the check the review said was absent, and it now runs on the sibling trace too.
The fix is `files/fix/fix.patch`, one file, local only. Nothing is sent upstream.
