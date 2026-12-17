module Shopee
  # Conexão das lojas Shopee (17/12/2026), no mesmo desenho do Mercado Livre:
  #   1. POST /api/shopee_shops/authorize → link assinado da Shopee, com um "state" de uso único no endereço de retorno;
  #   2. a Shopee devolve code + shop_id em GET /auth/shopee/callback, que só repassa ao front;
  #   3. o front (usuário logado) chama POST /api/shopee_shops/connect, que confere o state e troca o code pelos tokens.
  module OAuth
    REFRESH_MARGIN = 10.minutes

    module_function

    def redirect_uri(state) = "#{ENV.fetch('API_URL')}/auth/shopee/callback?state=#{CGI.escape(state)}"

    def connect!(company:, user:, code:, shop_id:, client: Shopee::Client.new)
      data = client.token(code: code, shop_id: shop_id)
      shop = company.shopee_shops.find_or_initialize_by(shop_id: shop_id.to_i)
      shop.assign_attributes(connected_by_user: user, env: client.env, status: "active", last_error: nil)
      store_tokens(shop, data)
      shop.save!
      refresh_info!(shop, client: client)
      shop
    end

    # Renova o token de acesso se estiver para vencer. Renovação recusada marca a loja para reconectar.
    def refresh!(shop, client: Shopee::Client.new, force: false)
      return shop if !force && shop.expires_at && shop.expires_at > REFRESH_MARGIN.from_now

      data = client.refresh(refresh_token: shop.refresh_token, shop_id: shop.shop_id)
      store_tokens(shop, data)
      shop.update!(status: "active", last_error: nil)
      shop
    rescue Shopee::Client::Error => e
      shop.update!(status: "reauth_required", last_error: e.message.truncate(250)) if e.is_a?(Shopee::Client::AuthError) || e.status.to_i.between?(400, 499)
      raise
    end

    # Nome e região da loja (apelido no Lunna), atualizados a cada sincronização.
    def refresh_info!(shop, client: Shopee::Client.new)
      info = client.shop_info(shop)
      shop.update!(shop_name: info["shop_name"].presence || shop.shop_name, region: info["region"].presence || shop.region)
    rescue Shopee::Client::Error => e
      Rails.logger.warn("Shopee shop_info #{shop.shop_id}: #{e.message}")
    end

    def store_tokens(shop, data)
      shop.access_token = data["access_token"]
      shop.refresh_token = data["refresh_token"].presence || shop.refresh_token
      shop.expires_at = Time.current + data["expire_in"].to_i.seconds
      shop.refresh_expires_at = 30.days.from_now if data["refresh_token"].present?
    end
  end
end
