# frozen_string_literal: true

require "spec_helper"

# appmap-scan probes for the public API v2 sales routes. Intent: only a token that carries
# edit_sales and belongs to the seller of the sale can revoke access to it.
describe "Probe: API v2 sale access revocation", :freeze_time, type: :request do
  before do
    @seller = create(:user)
    @other_seller = create(:user)
    @app = create(:oauth_application, owner: create(:user))
    @product = create(:product, user: @seller, price_cents: 100_00)
    @purchase = create(:purchase, link: @product)
    host! "test.gumroad.com"
  end

  it "revokes access to the seller's own sale with the edit_sales scope" do
    token = create("doorkeeper/access_token", application: @app, resource_owner_id: @seller.id, scopes: "edit_sales")

    put "/api/v2/sales/#{@purchase.external_id}/revoke_access", params: { access_token: token.token }, as: :json

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body["success"]).to be(true)
    expect(@purchase.reload.is_access_revoked).to be(true)
  end

  it "does not revoke access to another seller's sale" do
    token = create("doorkeeper/access_token", application: @app, resource_owner_id: @other_seller.id, scopes: "edit_sales")

    put "/api/v2/sales/#{@purchase.external_id}/revoke_access", params: { access_token: token.token }, as: :json

    expect(response.parsed_body["success"]).to be(false)
    expect(@purchase.reload.is_access_revoked).to be(false)
  end

  it "does not revoke access with a token that only carries view_sales" do
    token = create("doorkeeper/access_token", application: @app, resource_owner_id: @seller.id, scopes: "view_sales")

    put "/api/v2/sales/#{@purchase.external_id}/revoke_access", params: { access_token: token.token }, as: :json

    expect(response).to have_http_status(:forbidden)
    expect(@purchase.reload.is_access_revoked).to be(false)
  end
end
