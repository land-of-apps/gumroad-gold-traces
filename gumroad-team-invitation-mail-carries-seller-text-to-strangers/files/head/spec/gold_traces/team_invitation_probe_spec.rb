# frozen_string_literal: true

require "spec_helper"

# Focused probe for PR 7760: what a team invitation carries to a stranger, and how many an
# unreviewed or suspended seller can send. Real requests through routing and the controller,
# real MySQL and Redis, the mail rendered by the enqueued job. Each example logs what was
# persisted and delivered before asserting the intended outcome, so a failure still records
# the state.
describe "Probe: team invitations from an unreviewed seller (PR 7760)", type: :request do
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper

  SCAM_NAME = "GeekSquad charge of $499.99 posted, call 1-800-555-0100 to cancel"

  let(:seller) { create(:user, name: SCAM_NAME, username: "geeksq", user_risk_state: "not_reviewed") }

  around do |example|
    ActionController::Base.allow_forgery_protection = false
    example.run
  ensure
    ActionController::Base.allow_forgery_protection = true
  end

  before do
    host! VALID_REQUEST_HOSTS.first
    ActionMailer::Base.deliveries.clear
    $redis.flushdb
    # Devise mappings come from the routes, which Rails loads lazily; nothing before this request touches them.
    Rails.application.reload_routes! if Devise.mappings.empty?
  end

  # The test host never gets the session cookie back, so every request signs in afresh.
  def as_seller
    sign_in seller
    yield
  end

  def invite!(email)
    as_seller { post "/settings/team/invitations.json", params: { team_invitation: { email:, role: "admin" } }, as: :json }
    response
  end

  def log(label, values)
    line = "probe #{label}: #{values}"
    Rails.logger.info(line)
    $stderr.puts(line)
  end

  it "does not put the seller-written display name in the mail to a stranger" do
    invite!("stranger@example.com")
    perform_enqueued_jobs
    mail = ActionMailer::Base.deliveries.last
    body = mail&.html_part&.body&.decoded || mail&.body&.decoded || ""

    log "unreviewed sender mail", {
      status: response.status, success: response.parsed_body["success"],
      deliveries: ActionMailer::Base.deliveries.size,
      subject: mail&.subject,
      name_in_subject: mail&.subject&.include?(SCAM_NAME), name_in_body: body.include?(SCAM_NAME),
      email_in_body: body.include?(seller.email)
    }

    expect(response.parsed_body["success"]).to be(true)
    expect(mail.subject).not_to include(SCAM_NAME)
    expect(body).not_to include(SCAM_NAME)
  end

  it "stops an unreviewed seller at three invitations in total, revoked ones included" do
    3.times { |i| invite!("member#{i}@example.com") }
    seller.team_invitations.first.update_as_deleted!
    fourth = invite!("member3@example.com")
    perform_enqueued_jobs

    log "unreviewed sender fourth invitation", {
      status: fourth.status, success: fourth.parsed_body["success"], error: fourth.parsed_body["error_message"],
      invitations: seller.team_invitations.count, alive: seller.team_invitations.not_deleted.count,
      deliveries: ActionMailer::Base.deliveries.size
    }

    expect(fourth.parsed_body["success"]).to be(false)
    expect(seller.team_invitations.count).to eq(3)
    expect(ActionMailer::Base.deliveries.size).to eq(3)
  end

  it "refuses a suspended seller's resend (control: refused on both sides)" do
    invite!("member@example.com")
    invitation = seller.team_invitations.last
    seller.update!(user_risk_state: "suspended_for_tos_violation")
    ActionMailer::Base.deliveries.clear
    perform_enqueued_jobs
    ActionMailer::Base.deliveries.clear

    as_seller { put "/settings/team/invitations/#{invitation.external_id}/resend_invitation.json", as: :json }
    perform_enqueued_jobs

    log "suspended sender resend", {
      status: response.status, success: response.parsed_body["success"], error: response.parsed_body["error_message"],
      deliveries: ActionMailer::Base.deliveries.size
    }

    expect(response.parsed_body["success"]).to be(false)
    expect(ActionMailer::Base.deliveries.size).to eq(0)
  end
end
