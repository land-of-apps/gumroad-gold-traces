# frozen_string_literal: true

require "spec_helper"

# appmap-scan pass 2 probes for API v2 user, internal admin payouts, and two-factor login.
# Intent: scope and token checks stand in front of every write, and a wrong second factor does not sign in.
describe "Probe: API v2 user, admin payouts, and two-factor login", :freeze_time, type: :request do
  around do |example|
    ActionController::Base.allow_forgery_protection = false
    example.run
  ensure
    ActionController::Base.allow_forgery_protection = true
  end

  describe "API v2 user" do
    before do
      @owner = create(:user, name: "Before")
      @app = create(:oauth_application, owner: create(:user))
      host! "test.gumroad.com"
    end

    it "shows the resource owner with a view_public token" do
      token = create("doorkeeper/access_token", application: @app, resource_owner_id: @owner.id, scopes: "view_public")

      get "/api/v2/user", params: { access_token: token.token }, as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["success"]).to be(true)
      expect(response.parsed_body["user"]["name"]).to eq("Before")
    end

    it "updates the resource owner's name with an edit_profile token" do
      token = create("doorkeeper/access_token", application: @app, resource_owner_id: @owner.id, scopes: "edit_profile")

      put "/api/v2/user", params: { access_token: token.token, name: "After" }, as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["success"]).to be(true)
      expect(@owner.reload.name).to eq("After")
    end

    it "does not update the resource owner with a view_public token" do
      token = create("doorkeeper/access_token", application: @app, resource_owner_id: @owner.id, scopes: "view_public")

      put "/api/v2/user", params: { access_token: token.token, name: "After" }, as: :json

      expect(response).to have_http_status(:forbidden)
      expect(@owner.reload.name).to eq("Before")
    end
  end

  describe "internal admin payouts" do
    before do
      @user = create(:user)
      host! VALID_API_REQUEST_HOSTS.first
    end

    it "pauses payouts with a valid admin token and records the reason" do
      actor = create(:admin_user)
      plaintext_token = AdminApiToken.mint!(actor_user_id: actor.id)

      post "/internal/admin/payouts/pause",
           params: { user_id: @user.external_id, reason: "chargeback review" },
           headers: { "Authorization" => "Bearer #{plaintext_token}" },
           as: :json

      expect(response).to have_http_status(:ok)
      expect(@user.reload.payouts_paused_internally).to be(true)
      expect(@user.comments.where(comment_type: Comment::COMMENT_TYPE_PAYOUTS_PAUSED, content: "chargeback review").count).to eq(1)
    end

    it "does not pause payouts without an admin token" do
      post "/internal/admin/payouts/pause", params: { user_id: @user.external_id, reason: "chargeback review" }, as: :json

      expect(response).to have_http_status(:unauthorized)
      expect(@user.reload.payouts_paused_internally).to be(false)
      expect(@user.comments.count).to eq(0)
    end
  end

  describe "two-factor login" do
    before do
      @user = create(:user, two_factor_authentication_enabled: true)
      host! DOMAIN
    end

    def password_step
      post "/login", params: { user: { login_identifier: @user.email, password: @user.password } }
      expect(response.location).to start_with(two_factor_authentication_url)
    end

    it "signs in after the password step with a valid token" do
      password_step

      post "/two-factor?user_id=#{@user.encrypted_external_id}", params: { token: @user.otp_code }

      expect(response).to have_http_status(:see_other)
      expect(response.location).not_to include("/two-factor")
      expect(controller.send(:user_signed_in?)).to be(true)
    end

    it "does not sign in with a wrong token" do
      password_step

      post "/two-factor?user_id=#{@user.encrypted_external_id}", params: { token: "999999" }

      expect(response).to have_http_status(:see_other)
      expect(response.location).to start_with(two_factor_authentication_url)
      expect(controller.send(:user_signed_in?)).to be(false)
    end
  end
end
