# frozen_string_literal: true

require "spec_helper"

# Gold-trace scenarios for gold_traces/manifest.yaml: the two POSTs a buyer's download page makes
# that identify the purchase by id. Plain request specs, no Capybara; time frozen as in the refund trace.
describe "Gold trace: download page writes", :freeze_time, type: :request do
  before do
    @seller = create(:named_seller)
    @product = create(:product, user: @seller, name: "Recorded product")
    @purchase = create(:purchase, link: @product)
    @url_redirect = create(:url_redirect, purchase: @purchase, link: @product)
    host! DOMAIN
  end

  it "stores the buyer's answer to a post-purchase custom field" do
    field = create(:custom_field, seller: @seller, products: [@product], is_post_purchase: true, name: "Shipping note", field_type: CustomField::TYPE_TEXT)

    post "/purchase_custom_fields", params: { purchase_id: @purchase.external_id, custom_field_id: field.external_id, value: "Leave at the door", token: @url_redirect.token }

    expect(response).to have_http_status(:no_content)
    expect(@purchase.purchase_custom_fields.reload.pluck(:value)).to eq(["Leave at the door"])
  end

  it "records a consumption event for the download page" do
    post "/consumption_analytics", params: { event_type: "download", url_redirect_id: @url_redirect.external_id, purchase_id: @purchase.external_id, platform: "web" }, as: :json

    expect(response.parsed_body["success"]).to be(true)
    expect(ConsumptionEvent.where(purchase_id: @purchase.id).pluck(:event_type)).to eq(["download"])
    expect(DisputeEvidence::GenerateAccessActivityLogsService.perform(@purchase)).to include("accessed the product 1 time")
  end

  it "refuses a consumption event whose purchase_id is not the url_redirect's purchase" do
    stranger_url_redirect = create(:url_redirect, purchase: create(:purchase, link: @product), link: @product)

    post "/consumption_analytics", params: { event_type: "download", url_redirect_id: stranger_url_redirect.external_id, purchase_id: @purchase.external_id, platform: "web" }, as: :json

    expect(response.parsed_body["success"]).to be(false)
    expect(ConsumptionEvent.where(purchase_id: @purchase.id)).to be_empty
    expect(DisputeEvidence::GenerateAccessActivityLogsService.perform(@purchase)).to be_nil
  end
end
