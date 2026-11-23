# frozen_string_literal: true

require "spec_helper"

describe "Probe: which OAuth scopes may drive marketing actions (PR 7749)", type: :request do
  let(:seller) { create(:named_seller, twitter_handle: "seller", twitter_oauth_token: "tok", twitter_oauth_secret: "sec") }
  let(:product) { create(:product, user: seller) }
  let(:action) { create(:marketing_action, user: seller, link: product) }
  let!(:tweet) do
    WebMock.stub_request(:post, Marketing::XApi::TWEETS_URL)
      .to_return(status: 201, body: { data: { id: "123" } }.to_json, headers: { "Content-Type" => "application/json" })
  end

  before do
    create(:marketing_holdout_assignment, user: seller, marketing_holdout: false)
    Feature.activate_user(:auto_marketing, seller)
    host! "test.gumroad.com"
  end

  def log(label, values)
    line = "probe #{label}: #{values}"
    Rails.logger.info(line)
    $stderr.puts(line)
  end

  def token_with(scopes) = create("doorkeeper/access_token", resource_owner_id: seller.id, scopes:)

  def recommendations(token)
    get "/api/v2/products/#{product.external_id}/marketing/recommendations", params: { access_token: token.token }
    response
  end

  def approve_and_execute(token)
    params = { access_token: token.token, idempotency_key: action.api_idempotency_key, confirmation_token: action.confirmation_token }
    post "/api/v2/marketing_actions/#{action.external_id}/approve", params: params
    approve = response.status
    post "/api/v2/marketing_actions/#{action.external_id}/execute", params: params
    { approve:, execute: response.status, action: action.reload.status, tweets: WebMock::RequestRegistry.instance.times_executed(tweet.request_pattern) }
  end

  it "does not read recommendations with a broad account-only token" do
    r = recommendations(token_with("account"))
    log "account token recommendations", { status: r.status, channels: r.status == 200 ? r.parsed_body["channels"]&.map { _1["channel"] } : nil }

    expect(r.status).to eq(403)
  end

  it "does not approve and post a marketing action with a broad account-only token" do
    result = approve_and_execute(token_with("account"))
    log "account token approve+execute", result

    expect(result).to include(approve: 403, execute: 403, action: "recommended", tweets: 0)
  end

  it "posts with the edit_emails scope and refuses edit_products and no token (controls: same on both sides)" do
    ok = approve_and_execute(token_with("edit_emails"))
    other = recommendations(token_with("edit_products"))
    get "/api/v2/products/#{product.external_id}/marketing/recommendations"
    log "controls", { edit_emails: ok, edit_products: other.status, no_token: response.status }

    expect(ok).to include(approve: 200, execute: 200, action: "posted", tweets: 1)
    expect(other.status).to eq(403)
    expect(response.status).to eq(401)
  end
end
