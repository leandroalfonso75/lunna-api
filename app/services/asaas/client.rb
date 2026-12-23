# Cliente da API v3 do Asaas (cobrança das assinaturas do Lunna, só cartão de crédito).
# ASAAS_API_KEY (header access_token); ASAAS_ENV=production usa api.asaas.com, qualquer outro valor o sandbox.
# Dados de cartão só passam por aqui a caminho do Asaas: nunca são gravados nem registrados em log.
module Asaas
  class Error < StandardError
    attr_reader :status

    def initialize(message, status: nil)
      super(message)
      @status = status
    end
  end

  class Client
    SANDBOX = "https://api-sandbox.asaas.com/v3".freeze
    PRODUCTION = "https://api.asaas.com/v3".freeze

    def self.configured? = ENV["ASAAS_API_KEY"].present?

    def self.base_url = ENV["ASAAS_ENV"] == "production" ? PRODUCTION : SANDBOX

    def initialize(api_key: ENV["ASAAS_API_KEY"], base_url: self.class.base_url)
      raise Error, "Cobrança não configurada (ASAAS_API_KEY)." if api_key.blank?

      @http = Faraday.new(base_url, headers: { "access_token" => api_key, "User-Agent" => "Lunna", "Content-Type" => "application/json" }) do |f|
        f.options.timeout = 30
        f.options.open_timeout = 10
      end
    end

    def create_customer(attrs) = request(:post, "customers", attrs)

    # Assinatura no cartão: o Asaas valida o cartão agora e cobra em next_due_date (hoje = cobra na hora).
    def create_subscription(attrs) = request(:post, "subscriptions", attrs)

    # Troca o cartão de uma assinatura sem cobrar agora.
    def update_subscription_card(id, attrs) = request(:put, "subscriptions/#{id}/creditCard", attrs)

    def subscription(id) = request(:get, "subscriptions/#{id}")

    # Cobrança avulsa (créditos para imagens com IA, 22/12/2026): Pix ou cartão (o cliente paga na página do Asaas).
    def create_payment(attrs) = request(:post, "payments", attrs)

    def payment(id) = request(:get, "payments/#{id}")

    # QR Code do Pix da cobrança: { encodedImage (png em base64), payload (copia e cola), expirationDate }
    def pix_qr_code(id) = request(:get, "payments/#{id}/pixQrCode")

    def subscription_payments(id) = Array(request(:get, "subscriptions/#{id}/payments", limit: 20)["data"])

    def cancel_subscription(id)
      request(:delete, "subscriptions/#{id}")
    rescue Error => e
      raise unless e.status == 404 # já não existe no Asaas

      {}
    end

    private

    def request(method, path, body = nil)
      response =
        case method
        when :get then @http.get(path, body)
        when :delete then @http.delete(path)
        else @http.public_send(method, path, body.to_json)
        end
      data = response.body.present? ? JSON.parse(response.body) : {}
      return data if response.success?

      message = Array(data["errors"]).map { |e| e["description"] }.compact.join(" ").presence || "Asaas respondeu #{response.status}."
      raise Error.new(message, status: response.status)
    rescue Faraday::Error, JSON::ParserError => e
      raise Error, "Não foi possível falar com o Asaas agora (#{e.class.name.demodulize})."
    end
  end
end
