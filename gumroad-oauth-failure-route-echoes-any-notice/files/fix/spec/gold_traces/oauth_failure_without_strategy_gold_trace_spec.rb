# frozen_string_literal: true

require "spec_helper"

describe "OAuth failure route hit without a strategy", type: :request, aggregate_failures: true do
  before { host! VALID_REQUEST_HOSTS.first }

  it "a bare request is sent to login" do
    get "/users/auth/failure"

    expect(response).to redirect_to(login_path)
  end

  it "a request carrying only an error_description is sent to login and the text is not shown" do
    get "/users/auth/failure", params: { error_description: "Your payouts are on hold until you verify at evil.example" }

    expect(response).to redirect_to(login_path)
    expect(flash[:notice]).to be_nil
  end

  it "a request carrying only the async Twitter state is sent to login, not a blank self-closing page" do
    get "/users/auth/failure", params: { state: "async_link_twitter_account" }

    expect(response).to redirect_to(login_path)
  end

  it "a real Stripe Connect failure still carries its error_description to payments settings" do
    strategy = instance_double(OmniAuth::Strategies::StripeConnect, name: "stripe_connect")
    get "/users/auth/failure",
      params: { error_description: "This account cannot currently make live charges." },
      env: { "omniauth.error.strategy" => strategy }

    expect(response).to redirect_to(settings_payments_path)
    expect(flash[:notice]).to eq("This account cannot currently make live charges.")
  end
end
