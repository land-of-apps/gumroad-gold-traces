# frozen_string_literal: true

module CreateConsumptionEvent
  private
    def create_consumption_event!(params)
      return false if params[:url_redirect_id].blank? || ConsumptionEvent::EVENT_TYPES.exclude?(params[:event_type])

      url_redirect = UrlRedirect.find_by(id: ObfuscateIds.decrypt(params[:url_redirect_id]))
      return false if url_redirect.nil?

      # The purchase is the url_redirect's; a caller-supplied purchase_id may only agree with it.
      purchase_id = url_redirect.purchase_id
      return false if params[:purchase_id].present? && ObfuscateIds.decrypt(params[:purchase_id]) != purchase_id

      product_file_id = ObfuscateIds.decrypt(params[:product_file_id]) if params[:product_file_id].present?
      product_id = Purchase.find_by(id: purchase_id)&.link_id
      consumed_at = params[:consumed_at].present? ? Time.zone.parse(params[:consumed_at]) : Time.current

      ConsumptionEvent.create_event!(
        event_type: params[:event_type],
        platform: params[:platform],
        url_redirect_id: url_redirect.id,
        product_file_id:,
        purchase_id:,
        product_id:,
        consumed_at:,
        ip_address: request.remote_ip,
      )
      true
    end
end
