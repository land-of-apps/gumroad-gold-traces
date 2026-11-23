# Review: PR 8192 (store agent reads and sets a product's profile sections), BASE 195a7a961^ vs HEAD 195a7a961

Written from the recordings under tmp/appmap (sanitized, indexed) and gold_traces/baseline, read
with the tree script because the AppMap MCP tools were not available in this session.

## What the PR does (HEAD recordings of spec/controllers/api/v2/links_controller_sections_spec.rb)

`Api::V2::LinksController#update_sections` decrypts every id before touching the product, refuses
a list with an id that does not decode, reads `seller_profile_sections.pluck(:id)` for the product
under `with_lock`, refuses a list containing an id that is not the product's own ("refuses a
section that belongs to another product": `Link#sections=` is never reached for the foreign id),
and only then writes `links.json_data` and deletes the sections left out. 32 examples, all pass.

## Sibling: the product editor's own route (gold trace "reorders the product's own sections",
## probe spec/gold_traces/product_sections_dashboard_gold_trace_spec.rb, both revisions)

`PUT /links/:id/sections` goes through `LinksController#update_sections`. The recording shows
`authorize` (Pundit, product policy), then `ObfuscateIds.decrypt` per id, `Link#sections=`, the
`UPDATE links SET json_data`, then `SELECT seller_profile_sections WHERE product_id = ? AND id NOT
IN (...)` and one `DELETE FROM seller_profile_sections` per row. There is no read of the product's
section ids before the write and no check of the decrypt result:

- another seller's section id: `Link#sections= <- [82]` (the foreign row), `UPDATE links ... "sections":[82]`,
  `DELETE ... id = 80`, `DELETE ... id = 81` (both of the product's own sections), response 204
- an id that does not decode: `Link#sections= <- []` after decrypt returned nil, `UPDATE links ... "sections":[null]`,
  then the same two DELETEs, response 204

Identical on BASE (`07503fe4b`, parent of the PR plus rig) and HEAD. The PR added the guards to the
new API route only.

## Finding

The product editor's section route accepts section ids that are not the product's own, including
ids that do not decode, stores them (a foreign id, or `null`) in `links.json_data.sections`, and
then hard-deletes every section the product did have, because the delete is "everything not in
the submitted list" and the submitted list was never validated. One malformed request from the
seller's browser session (or a collaborator with edit rights, who passes `authorize`) wipes the
product's profile sections with a 204; the sections are destroyed, not soft-deleted. The foreign
row itself is not touched (the delete is scoped to the product), but the product now points at a
section of another seller.

Latent on both sides, left unfixed by the PR. Severity low to medium: the caller is already
authorized to edit the product, so this is data loss on bad input rather than a privilege
boundary, but the input shape (stale or mangled ids from a second tab, an agent, or a client
built on the public route) is ordinary, and the destroyed rows are unrecoverable.

## Fix shape

The same checks the PR gave the API route: refuse an id that does not decode, read the product's
own section ids inside the transaction and refuse any id outside that set, before the write and
the delete. Expected trace after the fix: `SELECT seller_profile_sections.id ... WHERE product_id = ?`
before `Link#sections=`, no `UPDATE links` and no `DELETE` on the two failing probes, a non-2xx
status, and the reorder example unchanged.
