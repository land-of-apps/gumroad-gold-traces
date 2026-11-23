# frozen_string_literal: true

require "spec_helper"

# Focused gold trace for account closure and staff state. Real routes, real MySQL, real Redis.
# Scenario A: the Gumroad account (hi@) closes through POST /users/deactivate; a team member of
# that account then hits the team-member-gated GET /admin/impersonate.
# Scenario B: a staff member closes their own account after a Helper/CLI admin token was issued
# through the real PKCE exchange; the token is then presented on /internal/admin routes.
# Scenario C: GdprDataErasureService (console-only, no route) on a staff account already closed.
describe "Account closure and staff state", type: :request do
  include Devise::Test::IntegrationHelpers

  around do |example|
    ActionController::Base.allow_forgery_protection = false
    example.run
  ensure
    ActionController::Base.allow_forgery_protection = true
  end

  let(:buyer) { create(:user, name: "Buyer") }

  def close_account_as(user)
    host! DOMAIN
    sign_in user, scope: :user
    post deactivate_account_path, as: :json
    body = response.parsed_body
    sign_out :user
    { status: response.status, success: body["success"], message: body["message"] }
  end

  def admin_gate_as(user)
    host! DOMAIN
    sign_in User.find(user.id), scope: :user
    get admin_impersonate_path(user_identifier: buyer.email)
    result = { status: response.status, location: response.location&.sub(%r{https?://[^/]+}, ""),
               impersonating: $redis.get(RedisKey.impersonated_user(user.id)).to_i == buyer.id }
    $redis.del(RedisKey.impersonated_user(user.id))
    sign_out :user
    result
  end

  def flags(*users)
    users.map { |u| u.reload; "#{u.name}(deleted=#{u.deleted?} team_member=#{u.is_team_member?})" }.join(" ")
  end

  it "A: closing the Gumroad account and the staff flag of its team members" do
    gumroad = create(:user, name: "Gumroad", email: ApplicationMailer::ADMIN_EMAIL, is_team_member: true)
    member = create(:user, name: "Member", is_team_member: true)
    create(:team_membership, user: member, seller: gumroad)
    outsider = create(:user, name: "Outsider", is_team_member: true)

    before = admin_gate_as(member)
    puts "probe A before closure: #{flags(gumroad, member, outsider)} member admin gate=#{before}"
    expect(before[:location]).to eq(products_path)
    expect(before[:impersonating]).to eq(true)

    closure = close_account_as(gumroad)
    puts "probe A closure: #{closure}"
    expect(closure[:success]).to eq(true)

    after = admin_gate_as(member)
    outsider_after = admin_gate_as(outsider)
    puts "probe A after closure: #{flags(gumroad, member, outsider)} member admin gate=#{after} outsider gate=#{outsider_after}"
    expect(gumroad.deleted?).to eq(true)
    expect(outsider_after[:impersonating]).to eq(true)
    expect(member.is_team_member?).to eq(false)
    expect(after[:location]).to eq(root_path)
    expect(after[:impersonating]).to eq(false)
  end

  it "B: a staff member closes their own account while holding an admin API token" do
    staff = create(:user, name: "Staffer", is_team_member: true)
    code_verifier = SecureRandom.hex(32)
    code = AdminApiAuthorizationCode.create_for!(actor_user: staff, code_challenge: AdminApiAuthorizationCode.code_challenge_for(code_verifier))

    host! API_DOMAIN
    post api_internal_admin_auth_exchange_path, params: { code:, code_verifier: }, as: :json
    expect(response.status).to eq(200)
    token = response.parsed_body["token"]
    auth = { "Authorization" => "Bearer #{token}" }

    get api_internal_admin_whoami_path, headers: auth
    before_whoami = response.status
    get info_api_internal_admin_users_path(email: buyer.email), headers: auth
    puts "probe B before closure: #{flags(staff)} whoami=#{before_whoami} users/info=#{response.status} email_in_body=#{response.body.include?(buyer.email)}"
    expect(before_whoami).to eq(200)
    expect(response.status).to eq(200)

    closure = close_account_as(staff)
    puts "probe B closure: #{closure} token_active=#{AdminApiToken.last.active?}"
    expect(closure[:success]).to eq(true)
    expect(staff.reload.deleted?).to eq(true)

    host! API_DOMAIN
    get api_internal_admin_whoami_path, headers: auth
    after_whoami = response.status
    get info_api_internal_admin_users_path(email: buyer.email), headers: auth
    puts "probe B after closure: #{flags(staff)} whoami=#{after_whoami} users/info=#{response.status} email_in_body=#{response.body.include?(buyer.email)}"

    post api_internal_admin_auth_revoke_path, headers: auth, as: :json
    get api_internal_admin_whoami_path, headers: auth
    puts "probe B after revoke: whoami=#{response.status}"
    expect(response.status).to eq(401)

    expect(staff.is_team_member?).to eq(false)
    expect(after_whoami).to eq(401)
  end

  it "C: GDPR erasure of a staff account that was closed earlier" do
    staff = create(:user, name: "Erased", is_team_member: true)
    admin = create(:user, name: "Operator", is_team_member: true)
    closure = close_account_as(staff)
    puts "probe C closure: #{closure} #{flags(staff)}"
    expect(staff.reload.deleted?).to eq(true)

    GdprDataErasureService.new(staff, performed_by: admin).perform!
    staff.reload
    puts "probe C after erasure: #{flags(staff)} email=#{staff.email.sub(/\d+/, 'N')} name=#{staff.name}"
    expect(staff.email).to end_with("@#{GdprDataErasureService::ANONYMIZED_EMAIL_DOMAIN}")
    expect(staff.is_team_member?).to eq(false)
  end
end
