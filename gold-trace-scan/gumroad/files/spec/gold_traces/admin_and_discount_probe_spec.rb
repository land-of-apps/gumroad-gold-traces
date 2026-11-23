# frozen_string_literal: true

require "spec_helper"

# appmap-scan probes for the internal admin API and the seller discount routes. Intent: an
# admin write needs a valid bearer token, and a discount is edited only by its own seller.
describe "Probe: admin token and discount ownership", :freeze_time, type: :request do
  include Devise::Test::IntegrationHelpers

  around do |example|
    ActionController::Base.allow_forgery_protection = false
    example.run
  ensure
    ActionController::Base.allow_forgery_protection = true
  end

  it "suspends a user for fraud with a valid admin token" do
    actor = create(:admin_user)
    plaintext_token = AdminApiToken.mint!(actor_user_id: actor.id)
    user = create(:user)
    host! VALID_API_REQUEST_HOSTS.first

    post "/internal/admin/users/suspend_for_fraud",
         params: { user_id: user.external_id },
         headers: { "Authorization" => "Bearer #{plaintext_token}" },
         as: :json

    expect(response).to have_http_status(:ok)
    expect(user.reload.suspended_for_fraud?).to be(true)
  end

  it "does not suspend a user without an admin token" do
    user = create(:user)
    host! VALID_API_REQUEST_HOSTS.first

    post "/internal/admin/users/suspend_for_fraud", params: { user_id: user.external_id }, as: :json

    expect(response).to have_http_status(:unauthorized)
    expect(user.reload.suspended_for_fraud?).to be(false)
  end

  it "does not let another seller rename a discount" do
    owner = create(:user)
    other_seller = create(:user)
    offer_code = create(:offer_code, user: owner, name: "Launch")
    host! DOMAIN
    sign_in other_seller, scope: :user

    put "/checkout/discounts/#{offer_code.external_id}", params: { name: "Taken over" }, as: :json

    expect(response).not_to have_http_status(:ok)
    expect(offer_code.reload.name).to eq("Launch")
  end
end
