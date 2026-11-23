# frozen_string_literal: true

require "spec_helper"

# Gold-trace scenario for gold_traces/manifest.yaml. A seller deletes one of two products
# through DELETE /links/:id; the product is soft-deleted, the sibling and the public profile stay.
# Plain request spec, no Capybara; time frozen as in the refund trace.
describe "Gold trace: product deletion", :freeze_time, type: :request do
  include Devise::Test::IntegrationHelpers

  around do |example|
    ActionController::Base.allow_forgery_protection = false
    example.run
  ensure
    ActionController::Base.allow_forgery_protection = true
  end

  before do
    @seller = create(:user, username: "deletingseller")
    @product = create(:product, user: @seller, name: "To delete")
    @sibling = create(:product, user: @seller, name: "Stays")
    create(:seller_profile_products_section, seller: @seller, shown_products: [@product.id, @sibling.id])
  end

  it "soft-deletes the product and leaves the sibling alive" do
    host! DOMAIN
    sign_in @seller, scope: :user

    delete link_path(@product.unique_permalink), as: :json

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body["success"]).to be(true)
    expect(@product.reload.deleted?).to be(true)
    expect(@sibling.reload.deleted?).to be(false)
    expect(@seller.links.alive.count).to eq(1)
  end
end
