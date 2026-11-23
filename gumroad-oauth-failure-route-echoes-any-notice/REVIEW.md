# REVIEW: gumroad 8157, the OAuth failure route still hands a strategy-less request to the connect branches

Reviewed PR: antiwork/gumroad#8157 "Stop a 500 when the OAuth failure route is hit without a strategy" (merged 2026-10-02).
BASE 99be1a694, HEAD 34b2b79e4. Review date: 2026-10-06. Read from the sanitized, indexed BASE and HEAD recordings of
`spec/gold_traces/oauth_failure_without_strategy_gold_trace_spec.rb` (four examples) with files/fixtree.py; the AppMap MCP
tools were not available as native tools in the session that wrote this.

## What the PR does (bare example)

`GET /users/auth/failure` with no `omniauth.error.strategy` on the request. On BASE the recording ends in
`User::OmniauthCallbacksController#failure !! NoMethodError` (Devise's `#failure` reading `failed_strategy.name`).
On HEAD the same request is `failure -> redirect_to -> 302 http://127.0.0.1/login`. The PR's guard sits in the
default branch of `failure`, just before `super`.

## Finding, latent on both sides

The same strategy-less request, with one query parameter, never reaches that guard because the earlier branches of
`failure` test only `params`:

```
GET /users/auth/failure?error_description=<caller's text>       (no omniauth.error.strategy)
  User::OmniauthCallbacksController#failure
    ActionController::Instrumentation#redirect_to
  -> 302 http://127.0.0.1/settings/payments      flash[:notice] = <caller's text>

GET /users/auth/failure?state=async_link_twitter_account         (no omniauth.error.strategy)
  User::OmniauthCallbacksController#failure
    ActionController::Renderers#render_to_body
      app_views_user_omniauth_callbacks_async_link_twitter_account_html_erb.render
  -> 200
```

Identical on BASE and HEAD (`files/evidence/base-tree.txt`, `head-tree.txt`). The route is reachable without any
OmniAuth flow (the PR's own premise), so anyone can mint a Gumroad URL that lands a visitor on the payments
settings page (or, logged out, on the login page, since the flash survives the sign-in redirect) showing text of the
link author's choosing as the site's own notice, and a second URL that answers a blank self-closing popup page.
The fourth example, a real Stripe Connect failure with a strategy on the request, redirects to
`/settings/payments` with its `error_description` as the notice on both sides, as intended.

## Classification

Latent, unchanged by the PR: the two parameter examples fail identically on BASE and HEAD
(`redirect to <http://127.0.0.1/settings/payments>` instead of login with the notice set; `200` instead of a redirect).
The PR closed the one no-strategy path that crashed and left the two that answer.
