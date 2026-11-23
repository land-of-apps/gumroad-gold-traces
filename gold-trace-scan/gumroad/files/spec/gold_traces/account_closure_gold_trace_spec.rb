# frozen_string_literal: true

require "spec_helper"

# Gold-trace scenario for gold_traces/manifest.yaml. A seller with the ordinary owned records
# (a live product with a purchase, a bank account, a custom domain, a draft post) closes the
# account through POST /users/deactivate. Plain request spec, no Capybara; time frozen as in the
# refund trace.
describe "Gold trace: account closure", :freeze_time, type: :request do
  include Devise::Test::IntegrationHelpers

  around do |example|
    ActionController::Base.allow_forgery_protection = false
    example.run
  ensure
    ActionController::Base.allow_forgery_protection = true
  end

  before do
    @seller = create(:user, username: "closingseller")
    @product = create(:product, user: @seller, name: "Live product")
    create(:purchase, link: @product, seller: @seller)
    @bank_account = create(:ach_account, user: @seller)
    @custom_domain = create(:custom_domain, user: @seller, domain: "closing-seller.example.com")
    @post = create(:installment, seller: @seller, link: @product, published_at: nil)
  end

  it "soft-deletes the seller and the owned records and frees the username" do
    host! DOMAIN
    sign_in @seller, scope: :user

    post deactivate_account_path, as: :json

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body["success"]).to be(true)

    @seller.reload
    expect(@seller.deleted?).to be(true)
    expect(@seller.read_attribute(:username)).to be_nil
    expect(@product.reload.deleted?).to be(true)
    expect(@bank_account.reload.deleted?).to be(true)
    expect(@custom_domain.reload.deleted?).to be(true)
  end
end
