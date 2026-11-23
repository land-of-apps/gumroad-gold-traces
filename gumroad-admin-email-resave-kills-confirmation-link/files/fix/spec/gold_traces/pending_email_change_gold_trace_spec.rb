# frozen_string_literal: true

require "spec_helper"

# PR 8176: re-saving the address already awaiting confirmation must not rotate the Devise
# confirmation token, or the link already mailed stops resolving. Two writers set a user's email:
# the seller's own Settings form and the internal admin API's update_email.
describe "Pending email change, re-submitted", type: :request, aggregate_failures: true do
  include Devise::Test::IntegrationHelpers

  let(:seller) { create(:named_seller) }
  let(:refund_policy_params) { { seller_refund_policy: { max_refund_period_in_days: "30", fine_print: nil } } }

  before do
    seller.update_columns(email: "test@example.com", unconfirmed_email: "new@example.com", confirmation_token: "existing-token")
  end

  def confirm_with_existing_link
    host! DOMAIN
    get "#{PROTOCOL}://#{DOMAIN}#{user_confirmation_path(confirmation_token: "existing-token")}"
  end

  it "Settings: re-saving the pending address keeps the token and the mailed link still confirms it" do
    host! VALID_REQUEST_HOSTS.first
    sign_in seller, scope: :user

    get settings_main_path
    csrf_token = Nokogiri::HTML(response.body).at_css("meta[name='csrf-token']")["content"]

    put settings_main_path,
      params: { user: refund_policy_params.merge(email: "new@example.com"), authenticity_token: csrf_token }

    expect(response).to have_http_status(:see_other)
    expect(seller.reload.confirmation_token).to eq("existing-token")
    expect(seller.unconfirmed_email).to eq("new@example.com")

    confirm_with_existing_link
    expect(flash[:notice]).to eq("Your account has been successfully confirmed!")
    expect(seller.reload.email).to eq("new@example.com")
    expect(seller.unconfirmed_email).to be_nil
  end

  context "admin API" do
    let(:staff) { create(:user, name: "Staffer", is_team_member: true) }
    let(:auth) do
      code_verifier = SecureRandom.hex(32)
      code = AdminApiAuthorizationCode.create_for!(actor_user: staff, code_challenge: AdminApiAuthorizationCode.code_challenge_for(code_verifier))
      host! API_DOMAIN
      post api_internal_admin_auth_exchange_path, params: { code:, code_verifier: }, as: :json
      expect(response.status).to eq(200)
      { "Authorization" => "Bearer #{response.parsed_body["token"]}" }
    end

    it "re-submitting the pending address keeps the token and the mailed link still confirms it" do
      post update_email_api_internal_admin_users_path, params: { user_id: seller.external_id, new_email: "new@example.com" }, headers: auth

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["pending_confirmation"]).to eq(true)
      expect(seller.reload.unconfirmed_email).to eq("new@example.com")
      expect(seller.confirmation_token).to eq("existing-token")

      confirm_with_existing_link
      expect(flash[:notice]).to eq("Your account has been successfully confirmed!")
      expect(seller.reload.email).to eq("new@example.com")
    end

    it "a different address still rotates the token and retires the mailed link" do
      post update_email_api_internal_admin_users_path, params: { user_id: seller.external_id, new_email: "another@example.com" }, headers: auth

      expect(response).to have_http_status(:ok)
      expect(seller.reload.unconfirmed_email).to eq("another@example.com")
      expect(seller.confirmation_token).not_to eq("existing-token")

      confirm_with_existing_link
      expect(response).to redirect_to(root_url)
      expect(seller.reload.email).to eq("test@example.com")
    end
  end
end
