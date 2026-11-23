# CLAIM

Quoting REVIEW.md (review date 2026-10-06, committed 8751fc8; HEAD 34b2b79e4 of antiwork/gumroad#8157):

> The same strategy-less request, with one query parameter, never reaches that guard because the earlier branches of
> `failure` test only `params`: [...] The route is reachable without any OmniAuth flow (the PR's own premise), so anyone
> can mint a Gumroad URL that lands a visitor on the payments settings page (or, logged out, on the login page, since
> the flash survives the sign-in redirect) showing text of the link author's choosing as the site's own notice, and a
> second URL that answers a blank self-closing popup page. [...] The PR closed the one no-strategy path that crashed
> and left the two that answer.

Claim: `GET /users/auth/failure` with no `omniauth.error.strategy` on the request redirects to `login_path` whatever
the query string carries: with `error_description=<text>` the response is a redirect to login and `flash[:notice]`
is nil; with `state=async_link_twitter_account` the response is a redirect, not a 200 page. A request that does carry
a Stripe Connect strategy must still redirect to `/settings/payments` with its `error_description` as the notice.

Failing examples on HEAD (and BASE): `spec/gold_traces/oauth_failure_without_strategy_gold_trace_spec.rb`,
"a request carrying only an error_description is sent to login and the text is not shown" and
"a request carrying only the async Twitter state is sent to login, not a blank self-closing page".

Expected after the local fix (files/fix/fix.patch, the PR's guard moved to the first line of `failure`, before any
branch reads `params`): both examples pass; the fix trace shows every strategy-less example as
`failure -> redirect_to -> 302` with no `render_to_body`; the Stripe Connect example is unchanged.
