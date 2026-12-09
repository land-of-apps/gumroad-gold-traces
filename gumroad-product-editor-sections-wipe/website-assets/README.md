# Website hero assets: product sections wipe, before and after a local fix

Prepared for issue #2. These are derivatives. The original recordings, diagrams and notes in this
case folder are unchanged.

## The pair

| File | Use | Size |
| --- | --- | --- |
| `before.png` | Hero, left or first | 1488 × 989 |
| `after.png` | Hero, right or second | 1488 × 816 |
| `before.html`, `after.html` | The same pictures as vector pages, for re-export | |

Both are drawn with the `appmap-diagram` skill (getappmap/skills) from real AppMap recordings. They use
the same five lanes in the same order, with the same names and colours. At 720 px wide each, all
labels stay readable.

### Captions

- Before: **Save reports success. Existing sections deleted.**
- After: **Invalid save rejected. Existing sections preserved.**

The captions are the subtitle of each picture, so they can't be lost. The titles are "Before the
local fix" and "With the local fix". The fix is a demonstration patch in this folder. It is not a
shipped or upstream fix.

### Alt text

- Before: "Sequence diagram recorded by AppMap. A product editor saves a section order containing one
  section id that does not decode. The server saves the product with an empty section, deletes both
  existing sections in the database, and answers 204 No Content, so the editor is told the save
  worked."
- After: "Sequence diagram recorded by AppMap with a local fix applied. The same save with the same
  bad section id is refused when the id fails to decode. The server answers 422 Unprocessable Entity.
  The product is not updated and no section is deleted."

### Names used in the pictures

| In the picture | What it is |
| --- | --- |
| Product P | the product the test edits |
| Sections A and B | the product's two existing sections |
| Seller's product editor | the recorded request spec, acting as the editor |
| Web request, Sections endpoint, Section id decoder, Database | the recorded HTTP request, `LinksController`, `ObfuscateIds.decrypt`, and the SQL |

## Source mapping

Both sides come from the same test:
`ignores a section id that does not decode instead of deleting every section` in
[`files/fix/spec/gold_traces/product_sections_dashboard_gold_trace_spec.rb`](../files/fix/spec/gold_traces/product_sections_dashboard_gold_trace_spec.rb).

| | Before | After |
| --- | --- | --- |
| Recording | `files/evidence/head-traces/Gold_trace_…_does_not_decode_….appmap.json` | `files/fix/gold_traces/baseline/appmaps/rspec/Gold_trace_…_does_not_decode_….appmap.json` |
| Drawn from | `derived/before.appmap.json` (a sanitized copy, see below) | the recording itself |
| Code | HEAD `195a7a961` (recorded at rig commit `ab2663119`, per the case README) | HEAD plus `files/fix/fix.patch`, commit `3a0576b7d` on `appmap-fix` |
| Events | 712 | 416 |
| `PUT /links/{id}/sections` | event 139 | event 139 |
| `LinksController#update_sections` | 318 | 318 |
| `ObfuscateIds.decrypt` (the id fails to decode) | 343 | 343 |
| `UPDATE links SET json_data` (`"sections":[null]`) | 525 | none |
| `DELETE FROM seller_profile_sections` | 581 and 583 | none |
| Response | 696: 204 | 400: 422 |

Event numbers for the before side are in the sanitized copy. `appmap sanitize` renumbers events from 1.
In the original they are 1655, 1834, 1859, 2041, 2097, 2099 and 2212. The event count, 712, is the
same in both files.

The fix in `fix.patch` decodes every id first and answers 422 if any is nil, before the transaction.
That matches the after recording: `decrypt`, then 422, with no product update and no section deletion.

## Redactions and what is left out

- **Sanitized copy.** `derived/before.appmap.json` is the before recording passed through `appmap sanitize` (CLI 3.209.1).
  The original still holds the test data's literal values in SQL text: product id 57, section ids 83
  and 84, sign-in timestamps and a request id. The copy has none of them (checked).
- **Hidden from both pictures, still in the recordings:**
  - the sign-in bookkeeping write `UPDATE users SET sign_in_count …`, which runs on both sides
    before the controller;
  - the permission check, the collaborator lookup and the cipher call under `decrypt`;
  - the reads around the save;
  - the test's own reads after the request.

  So the after picture shows no product update and no section deletion. It does not show that
  nothing was written.
- **Shown although it is a test quirk:** `GET /`, which the spec issues before signing in (see the case README).
- **Kept out:** the other-seller-id variant stays in the case and is not part of this pair.

The PNG files carry no text metadata. The pictures and alt text name no project, customer, commit or
raw id. This README does, for provenance.

## Checks done

- Both recordings were opened and counted: before 712 events, a 204, one `UPDATE links` and two
  `DELETE FROM seller_profile_sections`; after 416 events, a 422, no `UPDATE links` and no `DELETE`.
- `claim-on-head.txt` shows the test's assertions failing on HEAD
  (`Expected [nil] not to include nil`, `Expected 0 to eq 2`). `claim-on-fix-noagent.txt` shows
  `3 examples, 0 failures` with the fix.
- `files/fix/app/controllers/links_controller.rb` contains the patched lines from `fix.patch`.
- Both pictures rendered with no renderer warnings, and were checked side by side at 720 px wide.
- The HTML and PNG files were searched for raw ids, commit hashes and the project name. None were found.

## Remaining gaps

- **The case README calls `files/evidence/head-traces/` sanitized.** Its SQL text still holds
  literal test values. They are test data, not secrets. The originals were left as they are.
- **The original fix picture says "before any write".** Its subtitle and caption
  (`diagrams/sequence-fix.notes.json`, `diagrams/spec.json`) say "refused before any write" and
  "before anything is written". The sign-in write runs first, so the right wording is "no product
  update or section deletion". The originals were left unchanged, as the issue asked.
- **Commit `ab2663119` can't be checked from here.** It is the rig commit the before recording names.
  The case README says the rig is HEAD `195a7a961` plus the AppMap configuration and the spec. The
  rig repository is not in this one.
- **No standalone SVG.** The renderer writes HTML and PNG (1.5× scale). The HTML pages hold the
  vector drawing.
- **The repository is public.** Issue #2 calls it private. Everything here is safe to publish, but
  the provenance in this README is public too.

## Redraw

```sh
R=<getappmap/skills>/appmap-diagram/assets/render.mjs
node $R --appmap derived/before.appmap.json --notes notes/before.notes.json --out before.html --png
node $R --appmap ../files/fix/gold_traces/baseline/appmaps/rspec/Gold_trace_product_sections_from_the_product_editor_ignores_a_section_id_that_does_not_decode_instead_of_deleting_every_section.appmap.json \
  --notes notes/after.notes.json --out after.html --png
```
