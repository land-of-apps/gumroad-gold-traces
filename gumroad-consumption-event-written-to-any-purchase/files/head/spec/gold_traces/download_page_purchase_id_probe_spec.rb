# frozen_string_literal: true

require "spec_helper"

# Probe for PR 7928 (purchase custom field write requires the buyer's download token) and the
# other download-page POST that also identifies a purchase by its external id.
describe "Probe: download-page POSTs keyed by a purchase id", type: :request do
  let(:seller) { create(:named_seller) }
  let(:product) { create(:product, user: seller) }
  let!(:purchase) { create(:purchase, link: product) }
  let!(:url_redirect) { create(:url_redirect, purchase:, link: product) }
  let!(:stranger_purchase) { create(:purchase) }
  let!(:stranger_url_redirect) { create(:url_redirect, purchase: stranger_purchase) }

  before { host! DOMAIN }

  it "A (the PR's path): a stranger writes a post-purchase custom field knowing only the purchase id" do
    field = create(:custom_field, seller:, products: [product], is_post_purchase: true, name: "Shipping note", field_type: CustomField::TYPE_TEXT)
    post "/purchase_custom_fields", params: { purchase_id: purchase.external_id, custom_field_id: field.external_id, value: "attacker text" }
    puts "no token: #{response.status} stored=#{purchase.purchase_custom_fields.reload.pluck(:value)}"

    post "/purchase_custom_fields", params: { purchase_id: purchase.external_id, custom_field_id: field.external_id, value: "attacker text", token: stranger_url_redirect.token }
    puts "stranger's token: #{response.status} stored=#{purchase.purchase_custom_fields.reload.pluck(:value)}"

    post "/purchase_custom_fields", params: { purchase_id: purchase.external_id, custom_field_id: field.external_id, value: "buyer text", token: url_redirect.token }
    puts "buyer's token: #{response.status} stored=#{purchase.purchase_custom_fields.reload.pluck(:value)}"
  end

  it "B (neighbour): a stranger logs consumption events against another buyer's purchase and they reach the dispute evidence" do
    puts "before: events=#{ConsumptionEvent.where(purchase_id: purchase.id).count} log=#{DisputeEvidence::GenerateAccessActivityLogsService.perform(purchase).inspect}"

    post "/consumption_analytics", params: {
      event_type: "download",
      url_redirect_id: stranger_url_redirect.external_id,
      purchase_id: purchase.external_id,
      platform: "web",
      consumed_at: "2026-09-01T09:00:00Z",
    }, as: :json
    puts "stranger's own url_redirect, victim's purchase_id: #{response.status} #{response.parsed_body}"

    post "/consumption_analytics", params: {
      event_type: "watch",
      url_redirect_id: url_redirect.external_id,
      purchase_id: purchase.external_id,
      platform: "iphone",
      consumed_at: "2026-09-02T10:00:00Z",
    }, as: :json
    puts "victim's url_redirect id (from a receipt link), no login, no token: #{response.status} #{response.parsed_body}"

    events = ConsumptionEvent.where(purchase_id: purchase.id).order(:consumed_at)
    puts "events on the victim's purchase: #{events.map { |e| [e.event_type, e.platform, e.consumed_at.iso8601, e.ip_address, e.url_redirect_id == url_redirect.id ? 'own url_redirect' : 'foreign url_redirect'] }}"
    puts "dispute access log:\n#{DisputeEvidence::GenerateAccessActivityLogsService.perform(purchase)}"
  end
end
