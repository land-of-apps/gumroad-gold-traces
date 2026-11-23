# frozen_string_literal: true

require "spec_helper"

# appmap-scan pass 2 probes for settings/payments compliance info and settings/team invitations.
# Intent: only the owner (or a team admin) changes compliance info or invites members, and each
# accepted write lands as one consistent set of rows.
describe "Probe: compliance info and team invitations", :freeze_time, type: :request do
  include Devise::Test::IntegrationHelpers

  around do |example|
    ActionController::Base.allow_forgery_protection = false
    example.run
  ensure
    ActionController::Base.allow_forgery_protection = true
  end

  let(:compliance_params) do
    {
      first_name: "barnabas",
      last_name: "barnabastein",
      street_address: "123 barnabas st",
      city: "barnabasville",
      state: "NY",
      zip_code: "94104",
      dba: "barnie",
      is_business: "off",
      ssn_last_four: "6789",
      dob_month: "3",
      dob_day: "4",
      dob_year: "1955",
      phone: "+1#{GUMROAD_MERCHANT_DESCRIPTOR_PHONE_NUMBER.tr("()-", "")}",
    }
  end

  before do
    # Devise mappings (and Warden's default scope) come from routes, which are loaded lazily.
    Rails.application.reload_routes_unless_loaded
    @seller = create(:user)
    @compliance_info = create(:user_compliance_info, country: "United States", user: @seller)
    host! DOMAIN
  end

  def switch_to_seller_as(user, role)
    membership = create(:team_membership, user:, seller: @seller, role:)
    sign_in user, scope: :user
    post "/sellers/switch", params: { team_membership_id: membership.external_id }, as: :json
    expect(response).to have_http_status(:no_content)
  end

  it "replaces the owner's compliance info with a new alive row" do
    sign_in @seller, scope: :user

    put "/settings/payments", params: { user: compliance_params }

    expect(response).to redirect_to("/settings/payments")
    expect(flash[:alert]).to be_blank
    expect(@compliance_info.reload.deleted_at).to be_present
    expect(@seller.reload.alive_user_compliance_info.first_name).to eq("barnabas")
  end

  it "does not let a marketing team member update compliance info" do
    member = create(:user)
    switch_to_seller_as(member, TeamMembership::ROLE_MARKETING)

    put "/settings/payments", params: { user: compliance_params }

    expect(response).to redirect_to(dashboard_url)
    expect(@compliance_info.reload.deleted_at).to be_nil
    expect(@seller.reload.alive_user_compliance_info.first_name).to eq("Chuck")
  end

  it "lets the owner invite a new team member" do
    sign_in @seller, scope: :user

    post "/settings/team/invitations.json", params: { team_invitation: { email: "newmember@example.com", role: TeamMembership::ROLE_SUPPORT } }

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body["success"]).to be(true)
    expect(@seller.team_invitations.not_deleted.where(email: "newmember@example.com").count).to eq(1)
  end

  it "does not let a marketing team member invite" do
    member = create(:user)
    switch_to_seller_as(member, TeamMembership::ROLE_MARKETING)

    post "/settings/team/invitations.json", params: { team_invitation: { email: "newmember@example.com", role: TeamMembership::ROLE_SUPPORT } }

    expect(response).to have_http_status(:unauthorized)
    expect(@seller.team_invitations.where(email: "newmember@example.com").count).to eq(0)
  end

  it "creates the membership when the invitee accepts" do
    invitee = create(:user, email: "invitee@example.com")
    invitation = create(:team_invitation, seller: @seller, email: "invitee@example.com", role: TeamMembership::ROLE_SUPPORT)
    sign_in invitee, scope: :user

    get "/settings/team/invitations/#{invitation.external_id}/accept"

    expect(response).to have_http_status(:found)
    expect(flash[:alert]).to be_blank
    expect(invitation.reload.accepted_at).to be_present
    expect(@seller.seller_memberships.where(user: invitee, role: TeamMembership::ROLE_SUPPORT).count).to eq(1)
  end
end
