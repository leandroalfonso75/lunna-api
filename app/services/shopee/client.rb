require "openssl"

module Shopee
  # Cliente da Shopee Open Platform v2 (17/12/2026). Cada chamada é assinada com HMAC-SHA256 da Partner Key do app do
  # Lunna sobre "partner_id + caminho + timestamp" (e, nas chamadas da loja, "+ access_token + shop_id").
  # O Lunna só LÊ da Shopee nesta etapa (loja e anúncios).
  class Client
    HOSTS = { "live" => "https://partner.shopeemobile.com", "sandbox" => "https://partner.test-stable.shopeemobile.com" }.freeze

    class Error < StandardError
      attr_reader :status, :path, :code
      def initialize(status:, path:, body: nil, code: nil)
        @status, @path, @code = status, path, code
        super("Shopee: #{status || 'sem resposta'} em #{path}#{body.present? ? " — #{body.to_s.truncate(300)}" : ''}")
      end
    end
    class NotConfigured < Error; end
    class AuthError < Error; end # token inválido ou vencido: a loja precisa ser reconectada

    # Credenciais do app: as do Painel do Lunna; sem elas, as variáveis de ambiente.
    def self.credentials
      s = PlatformSetting.current
      id = s.shopee_partner_id.presence || ENV["SHOPEE_PARTNER_ID"].presence
      key = s.shopee_partner_key.presence || ENV["SHOPEE_PARTNER_KEY"].presence
      env = s.shopee_partner_id.present? ? s.shopee_env : (ENV["SHOPEE_ENV"].presence || "sandbox")
      { partner_id: id&.to_i, partner_key: key, env: HOSTS.key?(env) ? env : "sandbox" }
    end

    def self.configured? = credentials.values_at(:partner_id, :partner_key).all?(&:present?)

    def initialize(credentials: self.class.credentials, http: nil, clock: -> { Time.now.to_i })
      @partner_id = credentials[:partner_id]
      @partner_key = credentials[:partner_key]
      @env = credentials[:env]
      @http = http
      @clock = clock
      raise NotConfigured.new(status: nil, path: "/", body: "app da Shopee não configurado no Painel do Lunna") unless @partner_id.present? && @partner_key.present?
    end

    attr_reader :env

    # Link de autorização da loja (a pessoa entra na Shopee, escolhe a loja e autoriza o Lunna).
    def authorize_url(redirect)
      path = "/api/v2/shop/auth_partner"
      ts = @clock.call
      "#{host}#{path}?#{URI.encode_www_form(partner_id: @partner_id, timestamp: ts, sign: sign(path, ts), redirect: redirect)}"
    end

    def token(code:, shop_id:)
      post_public("/api/v2/auth/token/get", { code: code, shop_id: shop_id.to_i, partner_id: @partner_id })
    end

    def refresh(refresh_token:, shop_id:)
      post_public("/api/v2/auth/access_token/get", { refresh_token: refresh_token, shop_id: shop_id.to_i, partner_id: @partner_id })
    end

    def shop_info(shop) = get_shop("/api/v2/shop/get_shop_info", shop)

    # Anúncios: lista paginada (ids) e dados básicos em lotes de até 50.
    def item_list(shop, offset: 0, page_size: 100, status: %w[NORMAL UNLIST])
      get_shop("/api/v2/product/get_item_list", shop, offset: offset, page_size: page_size, item_status: status)
    end

    def item_base_info(shop, item_ids)
      get_shop("/api/v2/product/get_item_base_info", shop, item_id_list: item_ids.join(","))
    end

    private

    def host = HOSTS.fetch(@env)

    def sign(path, ts, token = nil, shop_id = nil)
      OpenSSL::HMAC.hexdigest("SHA256", @partner_key, "#{@partner_id}#{path}#{ts}#{token}#{shop_id}")
    end

    def post_public(path, body)
      ts = @clock.call
      response = http.post(path) do |req|
        req.params.update(partner_id: @partner_id, timestamp: ts, sign: sign(path, ts))
        req.headers["Content-Type"] = "application/json"
        req.body = body.to_json
      end
      parse(response, path)
    end

    def get_shop(path, shop, params = {})
      ts = @clock.call
      response = http.get(path) do |req|
        req.params.update(partner_id: @partner_id, timestamp: ts, access_token: shop.access_token, shop_id: shop.shop_id,
                          sign: sign(path, ts, shop.access_token, shop.shop_id))
        req.params.update(params.transform_keys(&:to_s))
      end
      parse(response, path)
    end

    # A Shopee responde 200 com "error" preenchido quando recusa; token inválido vira AuthError.
    def parse(response, path)
      data = (JSON.parse(response.body) rescue {})
      err = data["error"].presence
      if err || !(200...300).cover?(response.status)
        klass = err.to_s.match?(/invalid_acceess_token|invalid_access_token|invalid_token|error_auth|access_token/i) ? AuthError : Error
        raise klass.new(status: response.status, path: path, body: [ err, data["message"].presence ].compact.join(": "), code: err)
      end
      data
    rescue Faraday::ConnectionFailed, Faraday::TimeoutError => e
      raise Error.new(status: nil, path: path, body: e.message)
    end

    def http
      @http ||= Faraday.new(url: host) do |f|
        f.options.timeout = 30
        f.options.params_encoder = Faraday::FlatParamsEncoder
      end
    end
  end
end
