# Gumroad PR #7749, reviewed from its runtime behavior

**Verdict: the PR closes a latent authorization gap that was live on base. On base, an OAuth token
whose only scope is the broad legacy `account` reads a product's marketing recommendations,
approves the drafted copy and executes it: the recording shows `GET .../marketing/recommendations`
200 with four channels, `POST .../approve` 200, `POST .../execute` 200 running
`Marketing::XApi.post_tweet`, three `UPDATE marketing_actions` and the action left `posted` with a
tweet id, one request sent to the X tweets URL. On head the same token gets 403 on all three
requests immediately after `doorkeeper_authorize!`, the action stays `recommended` and nothing is
sent. A token with `edit_emails` posts on both sides; `edit_products` is 403 and no token is 401
on both sides.** ⚫→✅ on the one finding, no 🔴.

| | |
| --- | --- |
| Upstream | [antiwork/gumroad#7749](https://github.com/antiwork/gumroad/pull/7749) "Require the narrow OAuth scope for marketing actions", squash-merged 2026-09-17 13:22 EDT as `465a43051` |
| Base (2026-09-17 13:22:01 EDT) | `2907bb9f4`, main before the PR (its parent commit) |
| Head (2026-09-17 13:22:11 EDT) | `465a4305132d7e3e6871e54849e7ece44daaf6b1`, main after the PR |
| Recorded on | 2026-09-22 and 2026-09-23, both revisions on the same machine, same MySQL 8, Redis, Elasticsearch and MinIO containers, same agent, plus one base run with the agent disabled |
| Diff | 1 production line: `before_action { require_oauth_scope! :edit_emails }` on `Api::V2::MarketingActionsController`. Plus one sentence in `docs/marketing-api.md` and one controller spec example |
| Stack | Ruby 3.4.3, Rails, Doorkeeper, MySQL 8 in Docker, rspec request specs, AppMap Ruby agent 1.1.1, AppMap CLI 3.203.0 |
| Recorded | Real `GET /api/v2/products/:id/marketing/recommendations`, `POST /api/v2/marketing_actions/:id/approve` and `POST .../execute` with real Doorkeeper access tokens, through routing, the scope checks, the controller, `Marketing::Action` state transitions and `Marketing::XApi.post_tweet`. One stub: WebMock answering the X tweets URL with 201 |

## The finding in one paragraph

`Api::V2::BaseController#doorkeeper_authorize!(*scopes)` is `super(*scopes, :account)`: every v2
endpoint that asks for a scope also admits the broad legacy `account` scope. Newer endpoints with
a narrower boundary (`media`, `pages`, `direct_uploads`, `sales` revoke, `users` profile layout)
add `require_oauth_scope!`, which answers 403 unless the token itself holds the named scope. The
marketing controller, added with `before_action { doorkeeper_authorize! :edit_emails }` only, did
not. The probe mints a token with scopes `account` for a seller who has X credentials, has
`auto_marketing` on and is outside the holdout, and drives one action from recommendation to
post. On base the three requests answer 200, 200, 200; `Marketing::Action#approve_copy` writes
`approved`, `execute` writes `queued`, calls `Marketing::XApi.post_tweet`, and writes `posted`
with the external post id and URL; WebMock counts one request to `https://api.twitter.com/2/tweets`. On head
`doorkeeper_authorize!` still passes (the token is valid and `account` satisfies it) and the new
callback then renders `This endpoint requires the edit_emails scope.` 403 before any controller
action, on all three requests; the action row stays `recommended` and the tweets count is 0.

Severity: medium. The consequence on base is a public post on the seller's X account, made with
the seller's stored credentials, by a client that was never granted the marketing scope. It is
bounded by three things: the client must hold a valid `account` token for that seller (a scope
Gumroad still issues to legacy integrations), the seller must be in the auto-marketing rollout,
and the post is of copy the application itself drafted for the seller's own product. Base's API
document described the fallback as accepted, so the boundary was stated as well as implemented;
it is filed because it contradicts the rule every other new v2 endpoint follows and because the
action is irreversible and public, which is what the PR itself concludes.

## The evidence

The probe fails on base and passes on head (`files/{base,head}/gold_traces/evidence/probe.log`):

```
BASE  probe account token recommendations: {status: 200, channels: ["x", "instagram", "youtube", "tiktok"]}
      probe account token approve+execute: {approve: 200, execute: 200, action: "posted", tweets: 1}
      probe controls: {edit_emails: {approve: 200, execute: 200, action: "posted", tweets: 1}, edit_products: 403, no_token: 401}
      3 examples, 2 failures
HEAD  probe account token recommendations: {status: 403, channels: nil}
      probe account token approve+execute: {approve: 403, execute: 403, action: "recommended", tweets: 0}
      probe controls: {edit_emails: {approve: 200, execute: 200, action: "posted", tweets: 1}, edit_products: 403, no_token: 401}
      3 examples, 0 failures
```

Each line is logged from the response and the reloaded action row before the assertions run, so a
failing assertion does not erase it.

The request path from the recordings (`files/evidence/{base,head}-tree.txt`, from `files/tree.py`),
the `account`-only token:

    BASE  HTTP POST /api/v2/marketing_actions/{id}/approve
            Doorkeeper::Rails::Helpers#doorkeeper_authorize!          edit_emails or account: passes
            Api::V2::MarketingActionsController#approve
              Marketing::Action#approve_copy -> verify_confirmation!
              SQL UPDATE marketing_actions SET status = ?, approved_at ...
          -> 200
          HTTP POST /api/v2/marketing_actions/{id}/execute
            Doorkeeper::Rails::Helpers#doorkeeper_authorize!
            Api::V2::MarketingActionsController#execute
              Marketing::Action#verify_confirmation!
              SQL UPDATE marketing_actions SET status = ?, queued_at ...
              Marketing::XApi.post_tweet                               the request to X
              SQL UPDATE marketing_actions SET status = ?, external_post_id ...   posted
          -> 200

    HEAD  HTTP POST /api/v2/marketing_actions/{id}/approve
            Doorkeeper::Rails::Helpers#doorkeeper_authorize!          passes as on base
          -> 403                                                      require_oauth_scope!, no action
          HTTP POST /api/v2/marketing_actions/{id}/execute
            Doorkeeper::Rails::Helpers#doorkeeper_authorize!
          -> 403

The `edit_emails` control has the base tree on both sides. `require_oauth_scope!` is a private
method and is not itself in the recording (see Coverage and limits); it is the only code between
`doorkeeper_authorize!` returning and the 403 on head.

The same probe with the agent disabled (`APPMAP=false`) on base: `3 examples, 2 failures`, the
same logged state, no recording written (`files/evidence/base-noagent-probe.log`). The base
failures are assertions on the responses and the action row, not on a trace.

## Intended, confirmed by a recording ✅

- An `account`-only token is refused with 403 on recommendations, approve and execute, before any
  controller action, state transition or outbound request.
- A token carrying `edit_emails` still drives the whole flow: approve 200, execute 200, the action
  `posted`, one request to the X tweets URL. Same tree on both sides.
- Doorkeeper's own handling is preserved: no token is 401 (not 403) on both sides, and a token
  with an unrelated scope (`edit_products`) is 403 on both sides.

## Unintended 🔴

None. The `edit_emails`, `edit_products` and unauthenticated recordings are the same on both sides.

## Seen but not claimed

- The recommendations endpoint writes: on base the `account` token's `GET .../recommendations`
  ran `Marketing::Recommendations.copy_for` and inserted a `marketing_actions` row for the
  product inside the request. A draft, not a post, and the intended behavior of the endpoint for
  an authorized caller; noted because a GET that inserts is what made the broad token's read
  visible in the database.
- `docs/marketing-api.md` on base stated the `account` fallback as accepted. The document and the
  code agreed on base; the PR changes both. Whether any issued `account` token should have been
  able to reach a new, narrow-scope API is a policy the project settled with this PR, and this
  review follows the project's own answer.

## Security

The change adds one callback that refuses a valid token lacking the named scope, ordered after
`doorkeeper_authorize!` so that invalid and expired tokens keep their Doorkeeper 401 handling.
The recordings show the refusal fire on all three routes for the broad token, never for the
narrow one, and no path around it: the 403 is returned before `require_auto_marketing`,
`fetch_marketing_product` and `fetch_marketing_action`, so nothing about the seller's products or
actions is disclosed to the refused caller either.

## Coverage and limits

- Two gold traces (the license-key lookup request and the ordinary refund under frozen time), both
  stable across two recordings on both revisions (`Checked 2 trace(s): suitable and stable`).
  The compare between the revisions reports `Traces: 0 changed, 0 new, 0 removed. SQL: 0 new
  queries, 0 removed. API: no breaking change.` `covers --name` for `MarketingActionsController`,
  `doorkeeper_authorize!` and `Marketing::XApi`: `No baseline runs a code object matching` each.
  The changed code is reached by no ordinary gold trace, so the probe is the gold trace for this
  area.
- The Ruby agent hooks public and protected methods only, so the private
  `Api::V2::BaseController#doorkeeper_authorize!` and `#require_oauth_scope!` are absent from the
  recordings. `appmap.yml` names the gem's `Doorkeeper::Rails::Helpers#doorkeeper_authorize!`
  under `functions:` (label `security.authorization`) so the scope check that does run is visible.
- Only the X channel is executed. The X API is stubbed with WebMock at the HTTP boundary (201 with
  a tweet id); the application code up to and including `Marketing::XApi.post_tweet` and the
  status write after it are real, and the outbound request is counted by the stub.
- `show`, `cancel` and `create` on the same controller are covered by the same callback and were
  not exercised.
- The head baseline files under `files/head/gold_traces/baseline` have the same behavioral digest
  as base's.

## Reproduce

`reproduce.sh` in this directory: lays the recording setup, manifest, baseline and probe onto
both commits in a local clone, runs the probe on each (with `RECORD=1`, re-records the gold
traces and runs `covers`), prints the logged state and the request trees, and compares the
committed gold traces between the sides. `AGENT=0` runs the probe with the agent disabled.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
