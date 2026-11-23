# frozen_string_literal: true

require "spec_helper"

describe "Probe: the existing-files picker as seen by a collaborator (PR 7780)", type: :request do
  include Devise::Test::IntegrationHelpers

  let(:owner) { create(:user) }
  let(:product) { create(:product, user: owner, name: "Shared product") }
  let!(:shared_file) { create(:product_file, link: product, display_name: "shared-chapter.pdf") }
  let(:private_product) { create(:product, user: owner, name: "Owner private product") }
  let!(:private_file) { create(:product_file, link: private_product, display_name: "OWNER-PRIVATE-ledger.pdf") }
  let(:collaborator) { create(:collaborator, seller: owner, products: [product]).affiliate_user }
  let(:stranger) { create(:user) }

  before do
    host! VALID_REQUEST_HOSTS.first
    Rails.application.reload_routes! if Devise.mappings.empty?
  end

  def log(label, values)
    line = "probe #{label}: #{values}"
    Rails.logger.info(line)
    $stderr.puts(line)
  end

  def names(files)
    Array(files).map { _1["display_name"] || _1[:display_name] }
  end

  def picker(user, target)
    sign_in user # the test host does not carry the session cookie between requests
    get "/internal/products/#{target.unique_permalink}/existing_product_files.json"
    response
  end

  def edit_page(user, target)
    sign_in user
    get "/products/#{target.unique_permalink}/edit", headers: { "X-Inertia" => "true" }
    response
  end

  it "lists only the edited product's files in the collaborator's edit page payload" do
    r = edit_page(collaborator, product)
    files = r.status == 200 ? names(r.parsed_body.dig("props", "existing_files")) : nil
    log "collaborator edit page", { status: r.status, files: }

    expect(r.status).to eq(200)
    expect(files).to include("shared-chapter.pdf")
    expect(files).not_to include("OWNER-PRIVATE-ledger.pdf")
  end

  it "answers the collaborator's picker fetch with only the edited product's files" do
    r = picker(collaborator, product)
    files = r.status == 200 ? names(r.parsed_body["existing_files"]) : nil
    log "collaborator picker fetch", { status: r.status, files: }

    expect(r.status).to eq(200)
    expect(files).to eq(["shared-chapter.pdf"])
  end

  it "gives the owner the whole library and refuses everyone else (controls: same on both sides)" do
    o = picker(owner, product)
    owner_files = names(o.parsed_body["existing_files"])
    other = picker(collaborator, private_product)
    s = picker(stranger, product)
    log "controls", { owner: { status: o.status, files: owner_files },
                      collaborator_on_other_product: other.status, stranger: s.status }

    expect(owner_files).to match_array(["shared-chapter.pdf", "OWNER-PRIVATE-ledger.pdf"])
    expect(other.status).to eq(404)
    expect(s.status).to eq(404)
  end
end
