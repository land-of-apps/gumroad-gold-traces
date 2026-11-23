# frozen_string_literal: true

require "spec_helper"

# Gold-trace scenario for gold_traces/manifest.yaml. A seller rearranges a product's profile
# sections from the product editor (PUT /links/:id/sections). Sibling of the API route
# PUT /v2/products/:id/sections, which refuses section ids that are not the product's own and
# ids that do not decode. Plain request spec, no Capybara.
describe "Gold trace: product sections from the product editor", :freeze_time, :aggregate_failures, type: :request do
  include Devise::Test::IntegrationHelpers

  around do |example|
    ActionController::Base.allow_forgery_protection = false
    example.run
  ensure
    ActionController::Base.allow_forgery_protection = true
  end

  before do
    @seller = create(:user, username: "sectionseller")
    @product = create(:product, user: @seller, name: "Sectioned product")
    @first = create(:seller_profile_products_section, seller: @seller, product: @product, header: "First")
    @second = create(:seller_profile_products_section, seller: @seller, product: @product, header: "Second")
    @product.update!(sections: [@first.id, @second.id], main_section_index: 0)

    @other_seller = create(:user, username: "otherseller")
    @other_product = create(:product, user: @other_seller, name: "Someone else's product")
    @foreign = create(:seller_profile_products_section, seller: @other_seller, product: @other_product, header: "Foreign")
  end

  def put_sections(ids, main_section_index: 0)
    host! DOMAIN
    get "/"
    sign_in @seller, scope: :user
    put "/links/#{@product.unique_permalink}/sections", params: { sections: ids, main_section_index: }, as: :json
  end

  it "reorders the product's own sections" do
    put_sections([@second.external_id, @first.external_id])

    expect(response).to have_http_status(:no_content).or have_http_status(:ok)
    expect(@product.reload.sections).to eq([@second.id, @first.id])
    expect(@product.seller_profile_sections.count).to eq(2)
  end

  it "does not take another seller's section id and does not drop the product's own sections" do
    put_sections([@foreign.external_id])

    expect(@product.reload.sections).not_to include(@foreign.id)
    expect(@product.seller_profile_sections.count).to eq(2)
    expect(@foreign.reload).to be_present
  end

  it "ignores a section id that does not decode instead of deleting every section" do
    put_sections(["not-a-section-id"])

    expect(@product.reload.sections).not_to include(nil)
    expect(@product.seller_profile_sections.count).to eq(2)
  end
end
