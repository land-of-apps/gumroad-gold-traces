# frozen_string_literal: true

require "spec_helper"

# Focused gold trace for account closure with a full set of owned records. Real routes, real
# MySQL, real Redis, Sidekiq in fake mode so the queued jobs can be read back.
# Scenario A: a seller with live, purchase-disabled, banned, long-deleted and invalid products,
# invalid profile sections, an invalid draft post, a bank account and a custom domain closes
# through POST /users/deactivate; the public pages are then requested.
# Scenario B: a third-party OAuth token (edit_products) issued before closure is presented on
# /api/v2 after closure.
describe "Account closure and owned records", type: :request do
  include Devise::Test::IntegrationHelpers

  around do |example|
    ActionController::Base.allow_forgery_protection = false
    example.run
  ensure
    ActionController::Base.allow_forgery_protection = true
  end

  def close_account_as(user)
    host! DOMAIN
    sign_in user, scope: :user
    post deactivate_account_path, as: :json
    body = response.parsed_body
    sign_out :user
    { status: response.status, success: body["success"], message: body["message"] }
  end

  def state(record)
    record.reload
    attrs = { deleted: record.deleted_at.present? }
    attrs[:purchase_disabled] = record.purchase_disabled_at.present? if record.respond_to?(:purchase_disabled_at)
    attrs[:banned] = record.banned_at.present? if record.respond_to?(:banned_at)
    attrs
  end

  def queued_jobs
    Sidekiq::Worker.jobs.map { |j| "#{j['class']}(#{j['args'].join(',')})" }.sort
  end

  let(:seller) { create(:user, name: "Seller", username: "closingseller") }
  let!(:live) { create(:product, user: seller, name: "Live") }
  let!(:disabled) { create(:product, user: seller, name: "Disabled", purchase_disabled_at: 1.day.ago) }
  let!(:banned) { create(:product, user: seller, name: "Banned", banned_at: 1.day.ago) }
  let!(:old_deleted) { create(:product, user: seller, name: "Old", deleted_at: 1.year.ago) }
  let!(:invalid) { create(:product, user: seller, name: "Invalid").tap { |p| p.update_columns(name: nil) } }
  let!(:products_section) do
    create(:seller_profile_products_section, seller: seller, shown_products: [live.id, invalid.id]).tap do |s|
      s.update_column(:json_data, s.json_data.merge("default_product_sort" => "obsolete"))
    end
  end
  let!(:featured_section) do
    create(:seller_profile_featured_product_section, seller: seller, featured_product_id: invalid.id).tap do |s|
      s.update_column(:json_data, s.json_data.merge("obsolete" => true))
    end
  end
  let!(:draft_post) { create(:installment, seller: seller, link: live, published_at: nil).tap { |i| i.update_columns(message: "<p><br></p>") } }
  let!(:bank_account) { create(:ach_account_stripe_succeed, user: seller) }
  let!(:custom_domain) { create(:custom_domain, user: seller, domain: "shop.closingseller.test") }

  it "A: closing a seller with every kind of owned record, then the public pages" do
    Sidekiq::Worker.clear_all
    expect(invalid.reload).to be_invalid
    expect(products_section.reload).to be_invalid
    expect(featured_section.reload).to be_invalid
    expect(draft_post.reload).to be_invalid

    result = close_account_as(seller)
    puts "close: #{result}"
    puts "user: #{state(seller)} username=#{seller.username.inspect}"
    puts "live=#{state(live)} disabled=#{state(disabled)} banned=#{state(banned)} old=#{state(old_deleted)} invalid=#{state(invalid)}"
    puts "sections: products=#{products_section.reload.shown_products} featured=#{featured_section.reload.featured_product_id.inspect}"
    puts "post=#{state(draft_post)} bank=#{state(bank_account)} domain=#{state(custom_domain)}"
    puts "jobs: #{queued_jobs}"

    host! DOMAIN
    get "/l/#{live.unique_permalink}"
    puts "product page: #{response.status}"
    get "/closingseller"
    puts "profile by old username: #{response.status}"
    host! custom_domain.domain
    get "/"
    puts "custom domain root: #{response.status} location=#{response.location.inspect}"
    host! DOMAIN
    get "/l/#{live.unique_permalink}", params: { wanted: true }
    puts "product page wanted: #{response.status}"
    post "/purchases", params: { link_id: live.unique_permalink, email: "buyer@example.com", perceived_price_cents: live.price_cents, price_range: live.price_cents }, as: :json
    puts "purchase attempt: #{response.status} #{response.parsed_body.slice('success', 'error_message') rescue response.body[0, 120]}"
  end

  it "B: a third-party OAuth token issued before closure, used after closure" do
    Sidekiq::Worker.clear_all
    app = create(:oauth_application, owner: create(:user))
    token = create("doorkeeper/access_token", application: app, resource_owner_id: seller.id, scopes: "edit_products view_sales view_profile")
    puts "close: #{close_account_as(seller)}"

    host! DOMAIN
    get "/api/v2/user", params: { access_token: token.token }
    puts "GET /api/v2/user: #{response.status} #{response.parsed_body.dig('user')&.slice('name', 'email', 'user_id')}"
    get "/api/v2/products", params: { access_token: token.token }
    puts "GET /api/v2/products: #{response.status} count=#{response.parsed_body['products']&.size} names=#{response.parsed_body['products']&.map { |p| p['name'] }}"
    get "/api/v2/sales", params: { access_token: token.token }
    puts "GET /api/v2/sales: #{response.status} #{response.parsed_body.slice('success')}"
    post "/api/v2/products", params: { access_token: token.token, name: "After closure", price: 500 }
    body = response.parsed_body
    puts "POST /api/v2/products: #{response.status} success=#{body['success']} message=#{body['message'].inspect} published=#{body.dig('product', 'published')}"
    created = seller.links.reload.order(:id).last
    puts "created row: id=#{created&.id} name=#{created&.name.inspect} deleted=#{created&.deleted_at.present?} draft=#{created&.draft} alive_count=#{seller.links.visible.count}"
    if created && created.name == "After closure"
      get "/l/#{created.unique_permalink}"
      puts "new product page: #{response.status}"
    end
    puts "token still usable: #{token.reload.revoked_at.nil?} jobs: #{queued_jobs}"
  end

  it "C: a seller who has not closed, with the same invalid profile section, creates a product" do
    expect(products_section.reload).to be_invalid
    before = seller.links.count

    app = create(:oauth_application, owner: create(:user))
    token = create("doorkeeper/access_token", application: app, resource_owner_id: seller.id, scopes: "edit_products")
    host! DOMAIN
    post "/api/v2/products", params: { access_token: token.token, name: "Via API", price: 500 }
    body = response.parsed_body
    puts "API create: #{response.status} success=#{body['success']} message=#{body['message'].inspect}"

    sign_in seller, scope: :user
    post links_path, params: { link: { name: "Via UI", price_range: "5", native_type: "digital" } }
    puts "UI create: #{response.status} location=#{response.location&.sub(%r{https?://[^/]+}, '').inspect} alert=#{flash[:alert].inspect}"
    sign_out :user

    puts "products created: #{seller.links.reload.count - before}, section shown_products=#{products_section.reload.shown_products}"

    products_section.update_column(:json_data, products_section.json_data.except("default_product_sort").merge("default_product_sort" => "page_layout"))
    expect(products_section.reload).to be_valid
    post "/api/v2/products", params: { access_token: token.token, name: "Via API valid section", price: 500 }
    puts "API create with the section repaired: #{response.status} success=#{response.parsed_body['success']} created=#{seller.links.reload.count - before}"
  end
end
