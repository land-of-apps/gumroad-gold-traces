# frozen_string_literal: true

require "spec_helper"

# Gold-trace scenario for gold_traces/manifest.yaml. Mirrors
# "PurchaseRefunds refund purchase updates balance of seller and # paid downloads" and replays
# its cassette. Time is frozen so `updated_at` never lands in the same second as `created_at`
# on one run and the next on another, which changes the UPDATE statements and fails check --record.
describe "Gold trace: refund", :freeze_time, vcr: { cassette_name: "PurchaseRefunds/refund_purchase/updates_balance_of_seller_and_paid_downloads" } do
  include ActiveJob::TestHelper

  before do
    @initial_balance = 200
    @user = create(:user)
    @product = create(:product, user: @user)
    @purchase = create(:purchase_in_progress, link: @product, chargeable: create(:chargeable))
    @purchase.process!
    @purchase.mark_successful!
    create(:event, event_name: "purchase", purchase_id: @purchase.id, link_id: @product.id)
    @balance = create(:balance, user: @user, amount_cents: @initial_balance)
    @initial_num_paid_download = @product.sales.paid.count
  end

  it "refunds a successful purchase and moves the seller balance" do
    expect(@purchase.refund_and_save!(@user.id)).to be(true)

    @user.reload
    expect(@user.unpaid_balance_cents).to eq(@initial_balance - @purchase.payment_cents - @purchase.processor_fee_cents)
    expect(@purchase.reload.purchase_refund_balance).to eq(@balance)
    expect(@purchase.stripe_refunded).to be(true)
    expect(@product.sales.paid.count).to eq(@initial_num_paid_download - 1)
  end
end
