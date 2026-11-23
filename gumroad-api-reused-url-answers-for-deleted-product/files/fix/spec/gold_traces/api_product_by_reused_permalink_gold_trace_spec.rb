# frozen_string_literal: true

require "spec_helper"

# A deleted product's unique_permalink can now be another product's custom_permalink (PR 8162).
# Seller-facing lookups go through fetch_leniently (visible products only); the public API resolves
# `products/:id` with find_by(unique_permalink:) and no visibility scope.
describe "Products API by a reused slug", type: :request, aggregate_failures: true do
  let(:seller) { create(:user) }
  let(:oauth_application) { create(:oauth_application, owner: create(:user)) }
  let(:token) { create("doorkeeper/access_token", application: oauth_application, resource_owner_id: seller.id, scopes: "edit_products") }
  let!(:deleted) { create(:product, user: seller, name: "Old course", unique_permalink: "oldcourse").tap(&:mark_deleted!) }
  let!(:live) { create(:product, user: seller, name: "New course").tap { _1.update!(custom_permalink: "oldcourse") } }

  before { host! "test.gumroad.com" }

  it "shows the live product by external id" do
    get "/api/v2/products/#{live.external_id}", params: { access_token: token.token }

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body["product"]["custom_permalink"]).to eq("oldcourse")
  end

  it "shows the live product for its own custom permalink" do
    get "/api/v2/products/oldcourse", params: { access_token: token.token }

    expect(response.parsed_body["success"]).to eq(true)
    expect(response.parsed_body["product"]["id"]).to eq(live.external_id)
    expect(response.parsed_body["product"]["name"]).to eq("New course")
  end

  it "updates the live product, not the deleted one, by that permalink" do
    put "/api/v2/products/oldcourse", params: { access_token: token.token, name: "Renamed course" }

    expect(response.parsed_body["success"]).to eq(true)
    expect(live.reload.name).to eq("Renamed course")
    expect(deleted.reload.name).to eq("Old course")
  end
end
