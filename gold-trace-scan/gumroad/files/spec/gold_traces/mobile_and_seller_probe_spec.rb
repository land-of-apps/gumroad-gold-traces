# frozen_string_literal: true

require "spec_helper"

# appmap-scan probes for the mobile purchases API and the seller purchase routes. Intent: a
# purchase is written only by its own buyer (mobile library) or its own seller (dashboard).
describe "Probe: purchase ownership on write routes", :freeze_time, type: :request do
  include Devise::Test::IntegrationHelpers

  around do |example|
    ActionController::Base.allow_forgery_protection = false
    example.run
  ensure
    ActionController::Base.allow_forgery_protection = true
  end

  before do
    @seller = create(:user)
    @other_seller = create(:user)
    @buyer = create(:user)
    @other_buyer = create(:user)
    @product = create(:product, user: @seller)
    @purchase = create(:purchase, link: @product, purchaser: @buyer)
    @app = create(:oauth_application, owner: create(:user))
  end

  it "lets the buyer archive a purchase in the mobile library" do
    host! VALID_API_REQUEST_HOSTS.first
    token = create("doorkeeper/access_token", application: @app, resource_owner_id: @buyer.id, scopes: "mobile_api")

    post "/mobile/purchases/#{@purchase.external_id}/archive", params: { access_token: token.token, mobile_token: Api::Mobile::BaseController::MOBILE_TOKEN }, as: :json

    expect(response).to have_http_status(:ok)
    expect(@purchase.reload.is_archived).to be(true)
  end

  it "does not let another buyer delete the purchase from the mobile library" do
    host! VALID_API_REQUEST_HOSTS.first
    token = create("doorkeeper/access_token", application: @app, resource_owner_id: @other_buyer.id, scopes: "mobile_api")

    delete "/mobile/purchases/#{@purchase.external_id}", params: { access_token: token.token, mobile_token: Api::Mobile::BaseController::MOBILE_TOKEN }, as: :json

    expect(response).to have_http_status(:not_found)
    expect(@purchase.reload.is_deleted_by_buyer).to be(false)
  end

  it "does not let another seller revoke access to the sale" do
    host! DOMAIN
    sign_in @other_seller, scope: :user

    put "/purchases/#{@purchase.external_id}/revoke_access", as: :json

    expect(response).to have_http_status(:not_found)
    expect(@purchase.reload.is_access_revoked).to be(false)
  end
end
