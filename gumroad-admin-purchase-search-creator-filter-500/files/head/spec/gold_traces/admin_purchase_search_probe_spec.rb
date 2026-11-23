# frozen_string_literal: true

require "spec_helper"

# Focused gold trace: the admin purchase search with a creator filter (which joins links)
# combined with the charge-amount or purchase-date filter. Real admin API token, real MySQL.
describe "Admin purchase search with a creator filter", type: :request do
  let(:admin_user) { create(:admin_user) }
  let(:token) { AdminApiToken.mint!(actor_user_id: admin_user.id) }
  let(:seller) { create(:named_seller) }
  let(:product) { create(:product, user: seller, price_cents: 9869) }
  let!(:purchase) { create(:purchase, link: product, created_at: Time.zone.local(2026, 9, 21, 12, 0, 0)) }
  let!(:other_purchase) { create(:purchase) }

  before { host! API_DOMAIN }

  # answer errors the way the deployed app does (500) instead of re-raising into the spec
  around do |example|
    env = Rails.application.env_config
    previous = env["action_dispatch.show_exceptions"]
    env["action_dispatch.show_exceptions"] = :all
    example.run
  ensure
    env["action_dispatch.show_exceptions"] = previous
  end

  # the serializer asks Stripe Radar for a risk level per result; that is the only external call
  let!(:stripe) do
    WebMock.stub_request(:get, %r{https://api\.stripe\.com/v1/charges/.+})
      .to_return(status: 200, body: { id: "ch_x", outcome: { risk_level: "normal" } }.to_json, headers: { "Content-Type" => "application/json" })
  end

  def search(params)
    get "/internal/admin/purchases/search", params:, headers: { "Authorization" => "Bearer #{token}" }
    body = response.parsed_body
    { status: response.status, count: body["count"], ids: Array(body["purchases"]).map { it["id"] } }
  end

  it "finds the creator's purchase by charge amount" do
    r = search(creator_email: seller.email, charge_amount: "98.69")
    warn "probe creator_email+charge_amount: #{r.inspect}"
    expect(r).to include(status: 200, count: 1)
    expect(r[:ids]).to eq([purchase.external_id_numeric.to_s])
  end

  it "finds the creator's purchase by purchase date" do
    r = search(creator_email: seller.email, purchase_date: "2026-09-21")
    warn "probe creator_email+purchase_date: #{r.inspect}"
    expect(r).to include(status: 200, count: 1)
    expect(r[:ids]).to eq([purchase.external_id_numeric.to_s])
  end

  it "controls: each filter works alone" do
    alone = {
      creator_email: search(creator_email: seller.email).slice(:status, :count),
      charge_amount: search(charge_amount: "98.69").slice(:status, :count),
      purchase_date: search(purchase_date: "2026-09-21").slice(:status, :count),
      no_token: begin
        get "/internal/admin/purchases/search", params: { charge_amount: "98.69" }
        response.status
      end
    }
    warn "probe controls: #{alone.inspect}"
    expect(alone).to include(
      creator_email: { status: 200, count: 1 },
      charge_amount: { status: 200, count: 1 },
      no_token: 401
    )
    expect(alone[:purchase_date][:status]).to eq(200)
  end
end
