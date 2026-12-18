# Chamadas à OpenRouter das fotos do "Criar Produto com IA": imagem (com as fotos reais anexadas) e conferência (JSON).
# Sempre pede o custo real da chamada (usage.include) para o registro de cada geração.
module Catalog
  module Images
    class OpenRouter
      URL = "https://openrouter.ai/api/v1/chat/completions"

      class Error < StandardError
        attr_reader :cost

        def initialize(msg, cost: nil)
          super(msg)
          @cost = cost
        end
      end

      def initialize(key, http: nil)
        @key = key
        @http = http || Faraday.new { |f| f.options.timeout = 240; f.options.open_timeout = 15 }
      end

      # => [bytes, mime, cost_usd]
      def image(model, prompt, ref_urls)
        data = post(model: model, modalities: %w[image text], messages: [ { role: "user", content: content(prompt, ref_urls) } ])
        url = data.dig("choices", 0, "message", "images", 0, "image_url", "url").to_s
        m = url.match(%r{\Adata:(image/[a-z+]+);base64,(.+)\z}m)
        raise Error.new("o modelo #{model} não devolveu imagem", cost: cost_of(data)) unless m

        [ Base64.decode64(m[2]), m[1], cost_of(data) ]
      end

      # => [hash, cost_usd]
      # reasoning: false desliga o raciocínio do modelo, que conta no limite de tamanho e pode deixar a resposta sem texto
      def json(model, prompt, image_urls, max_tokens: 4000, reasoning: nil)
        body = { model: model, max_tokens: max_tokens, messages: [ { role: "user", content: content(prompt, image_urls) } ] }
        body[:reasoning] = { enabled: reasoning } unless reasoning.nil?
        data = post(body)
        text = data.dig("choices", 0, "message", "content").to_s.gsub(/```(?:json)?/i, "")
        [ JSON.parse(text[/\{.*\}/m] || "{}"), cost_of(data) ]
      rescue JSON::ParserError
        reason = data&.dig("choices", 0, "finish_reason")
        Rails.logger.warn("[catalog images] resposta sem JSON válido (#{reason}): #{text.to_s.first(300)}")
        # "_cortada": a resposta passou do limite de tamanho (quem chamou pode pedir de novo, mais curta)
        [ { "_cortada" => reason.to_s == "length" }, cost_of(data) ]
      end

      private

      def content(text, urls) = [ { type: "text", text: text } ] + Array(urls).map { |u| { type: "image_url", image_url: { url: u } } }

      def cost_of(data) = data.dig("usage", "cost")&.to_f

      def post(body)
        response = @http.post(URL) do |req|
          req.headers["Authorization"] = "Bearer #{@key}"
          req.headers["Content-Type"] = "application/json"
          req.headers["X-Title"] = "Lunna"
          req.body = body.merge(usage: { include: true }).to_json
        end
        unless (200...300).cover?(response.status)
          raise Error, Ai::Platform::UNAVAILABLE if Ai::Platform.unavailable_response?(response.status, response.body, body[:model])

          raise Error, "a IA não respondeu (status #{response.status})"
        end

        JSON.parse(response.body)
      rescue Faraday::TimeoutError, Faraday::ConnectionFailed
        raise Error, "a IA demorou demais para responder"
      end
    end
  end
end
