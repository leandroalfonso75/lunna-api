# Painel do Lunna › Shopee (17/12/2026): o app do Lunna na Shopee Open Platform.
# GET   /api/admin/shopee → partner_id, se a key está cadastrada (só os 4 últimos caracteres) e o ambiente
# PATCH /api/admin/shopee {shopee_partner_id, shopee_partner_key?, remove_shopee_partner_key?, shopee_env}
module Admin
  class ShopeeController < BaseController
    def show = render(json: payload)

    def update
      s = PlatformSetting.current
      s.shopee_partner_id = params[:shopee_partner_id].to_s.strip.presence if params.key?(:shopee_partner_id)
      s.shopee_env = params[:shopee_env].to_s if params[:shopee_env].present?
      if ActiveModel::Type::Boolean.new.cast(params[:remove_shopee_partner_key])
        s.shopee_partner_key = nil
      elsif params[:shopee_partner_key].present?
        s.shopee_partner_key = params[:shopee_partner_key].to_s.strip
      end
      if s.shopee_partner_id.present? && s.shopee_partner_id !~ /\A\d+\z/
        return render_errors([ "O Partner ID tem só números." ], status: :unprocessable_content)
      end

      s.updated_by_email = Current.user.email
      s.save!
      render json: payload
    rescue ActiveRecord::RecordInvalid => e
      render_errors(e.record.errors.full_messages, status: :unprocessable_content)
    end

    private

    def payload
      s = PlatformSetting.current
      { shopee: { partner_id: s.shopee_partner_id, key_hint: s.shopee_key_hint, env: s.shopee_env,
                  configured: s.shopee_partner_id.present? && s.shopee_partner_key.present?,
                  redirect_url: "#{ENV.fetch('API_URL', '')}/auth/shopee/callback", shops: ShopeeShop.count } }
    end
  end
end
