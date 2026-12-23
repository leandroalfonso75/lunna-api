# Chamada simples (sem streaming) à OpenRouter pedindo um JSON de volta, com a chave e os modelos da IA única do Lunna
# (Ai::Platform, Painel do Lunna): o de texto, ou o de ler fotos quando vão imagens. Cada chamada fica em AiUsage.
module Ai
  class JsonChat
    URL = "https://openrouter.ai/api/v1/chat/completions"

    class Error < StandardError; end

    # images: URLs de fotos enviadas junto (ex.: fotos do anúncio) — usa o modelo com visão.
    def self.call(company, system:, user:, http: nil, max_tokens: 2000, images: [], feature: "texto") =
      new(company, system, user, http, max_tokens, images, feature).call

    def initialize(company, system, user, http, max_tokens, images = [], feature = "texto")
      @feature = feature
      @images = Array(images).compact.first(10)
      @company = company
      @system = system
      @user = user
      @http = http || Faraday.new { |f| f.options.timeout = 90; f.options.open_timeout = 10 }
      @max_tokens = max_tokens
    end

    def call
      TextQuota.check!(@company) # limite de gerações de texto do plano (23/12/2026)
      key = Platform.key!
      model = @images.any? ? Platform.vision_model : Platform.text_model
      response = @http.post(URL) do |req|
        req.headers["Authorization"] = "Bearer #{key}"
        req.headers["Content-Type"] = "application/json"
        req.headers["X-Title"] = "Lunna"
        content = @images.any? ? [ { type: "text", text: @user } ] + @images.map { |url| { type: "image_url", image_url: { url: url } } } : @user
        req.body = { model: model, max_tokens: @max_tokens, reasoning: { enabled: false }, response_format: { type: "json_object" },
                     usage: { include: true },
                     messages: [ { role: "system", content: @system }, { role: "user", content: content } ] }.to_json
      end
      unless (200...300).cover?(response.status)
        raise Error, Platform::UNAVAILABLE if Platform.unavailable_response?(response.status, response.body, model)

        raise Error, "A IA não respondeu agora (status #{response.status}). Tente de novo."
      end

      data = JSON.parse(response.body)
      Platform.record_usage(@company, @feature, model, data)
      text = data.dig("choices", 0, "message", "content").to_s
      JSON.parse(text[/\{.*\}/m] || "{}")
    rescue Platform::Unavailable => e
      raise Error, e.message
    rescue JSON::ParserError
      raise Error, "A IA devolveu uma resposta que o Lunna não entendeu. Tente de novo."
    rescue Faraday::ConnectionFailed, Faraday::TimeoutError
      raise Error, "A IA demorou demais para responder. Tente de novo."
    end
  end
end
