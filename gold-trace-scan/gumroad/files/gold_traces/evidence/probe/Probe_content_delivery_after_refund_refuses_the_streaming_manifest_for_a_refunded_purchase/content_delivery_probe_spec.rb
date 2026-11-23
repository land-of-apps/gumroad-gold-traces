# frozen_string_literal: true

require "spec_helper"

# appmap-scan probes for content delivery. Intent: a refunded purchase no longer reaches
# any of the download routes that hand out file locations. Plain request specs, time frozen.
describe "Probe: content delivery after refund", :freeze_time, type: :request do
  before do
    @seller = create(:named_seller)
    @product = create(:product, user: @seller, name: "Recorded video product")
    @video = create(:streamable_video)
    @product.product_files << @video
    @product.save!
    @purchase = create(:purchase, link: @product)
    @url_redirect = create(:url_redirect, purchase: @purchase, link: @product)
    @purchase.update!(stripe_refunded: true)
    host! DOMAIN
  end

  it "refuses the file download page for a refunded purchase" do
    get "/r/#{@url_redirect.token}"

    expect(response).to have_http_status(:not_found)
  end

  it "refuses the streaming manifest for a refunded purchase" do
    pending "smil is not behind check_permissions on e33840b"
    get "/r/#{@url_redirect.token}/#{@video.external_id}/stream.smil"

    expect(response).not_to have_http_status(:ok)
    expect(response.body).not_to include("cloudfront")
  end

  it "refuses the media urls for a refunded purchase" do
    pending "media_urls is not behind check_permissions on e33840b"
    get "/media_urls/#{@url_redirect.token}", params: { file_ids: [@video.external_id] }

    expect(response).not_to have_http_status(:ok)
    expect(response.body).not_to include(@video.external_id)
  end
end
