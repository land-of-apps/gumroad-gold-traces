# frozen_string_literal: true

require "spec_helper"

# Probe for PR #7861: the charge went through (stripe_transaction_id set) but the purchase was
# never marked successful, so succeeded_at is nil when the refund looks for the balance to debit.
describe "Probe: refund of a purchase never marked successful", :freeze_time, vcr: { cassette_name: "PurchaseRefunds/refund_purchase/updates_balance_of_seller_and_paid_downloads" } do
  include ActiveJob::TestHelper

  before do
    @user = create(:user)
    @product = create(:product, user: @user)
    # The factory stamps succeeded_at on every purchase; in the app only the successful transition does.
    @purchase = create(:purchase_in_progress, link: @product, chargeable: create(:chargeable), succeeded_at: nil)
    @purchase.process!
    @balance = create(:balance, user: @user, amount_cents: 200)
  end

  it "refunds and debits the seller's unpaid balance" do
    expect(@purchase.stripe_transaction_id).to be_present
    expect(@purchase.succeeded_at).to be_nil

    processor_refund_calls = 0
    allow(ChargeProcessor).to receive(:refund!).and_wrap_original do |m, *args, **kwargs|
      processor_refund_calls += 1
      m.call(*args, **kwargs)
    end

    result = begin
      @purchase.refund_and_save!(@user.id)
    rescue StandardError => e
      e
    end

    # Recorded on both revisions before any assertion, so the trace carries the persisted state.
    persisted = {
      processor_refund_calls:,
      stripe_refunded: @purchase.reload.stripe_refunded,
      refund_rows: @purchase.refunds.count,
      balance_transactions: BalanceTransaction.where(refund_id: @purchase.refunds.pluck(:id)).count,
      balance_amount_cents: @balance.reload.amount_cents,
    }
    Rails.logger.info("probe persisted state: #{persisted}")

    expect(result).to be(true), -> { "#{result.class}: #{result.message}\n#{result.backtrace.grep(/app\//).first(3).join("\n")}" }
    expect(persisted[:processor_refund_calls]).to eq(1)
    expect(persisted[:stripe_refunded]).to be(true)
    expect(persisted[:refund_rows]).to eq(1)
    expect(persisted[:balance_transactions]).to eq(1)
    expect(persisted[:balance_amount_cents]).to eq(200 - @purchase.payment_cents - @purchase.processor_fee_cents)
  end
end
