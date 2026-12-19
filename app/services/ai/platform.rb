# IA única do Lunna (10/12/2026, decisão do dono): todas as funções de IA usam a chave da OpenRouter e os modelos do
# Painel do Lunna (`PlatformSetting`). Os clientes não contratam IA nem OpenRouter; a Lunna paga e o custo de cada chamada
# fica registrado por empresa (`AiUsage`, e as tabelas das fotos).
#
# - Modelo de texto: rascunhos, títulos, ficha técnica, respostas, contestações, plano de ação.
# - Modelo para ler fotos: quando a chamada leva imagens (vazio = o de texto; o Claude Sonnet lê imagens).
# - Modelo de imagens: gerar fotos e artes.
# Sem chave, ou com um modelo que saiu da OpenRouter, a tela mostra UNAVAILABLE e o Painel mostra o alerta
# (`ai_alert_*`) com o modelo e a resposta da OpenRouter.
module Ai
  module Platform
    UNAVAILABLE = "A IA está indisponível no momento; o administrador do Lunna foi avisado.".freeze
    MODELS_URL = "https://openrouter.ai/api/v1/models".freeze

    class Unavailable < StandardError
      def initialize(msg = UNAVAILABLE) = super
    end

    module_function

    def setting = PlatformSetting.current

    def configured? = setting.openrouter_api_key.present?

    # => a chave; sem chave registra o alerta e levanta Unavailable
    def key!
      key = setting.openrouter_api_key
      return key if key.present?

      alert!(nil, "Sem chave da OpenRouter no Painel do Lunna.")
      raise Unavailable
    end

    def text_model = setting.ai_text_model
    def vision_model = setting.ai_vision_model.presence || text_model
    def image_model = setting.ai_image_model

    # marca de cada modelo, para a tela mostrar o logotipo da IA realmente em uso (19/12/2026)
    def brands(*models) = models.filter_map { |m| m.to_s[/claude|gemini/i]&.downcase }.uniq

    # Resposta da OpenRouter que não deu certo: modelo inexistente/retirado (404, ou 400 dizendo que o modelo não é
    # válido) vira alerta no Painel e a mensagem padrão para o usuário. Devolve true quando tratou como indisponível.
    def unavailable_response?(status, body, model)
      text = body.to_s
      gone = status.to_i == 404 || (status.to_i == 400 && text.match?(/not a valid model|no longer available|model.*not.*found/i))
      key_problem = [ 401, 403 ].include?(status.to_i)
      no_credits = status.to_i == 402
      return false unless gone || key_problem || no_credits

      detail = (JSON.parse(text).dig("error", "message") rescue nil).presence || text.first(300)
      alert!(gone ? model : nil, gone ? "O modelo #{model} não está disponível na OpenRouter: #{detail}" :
                                 key_problem ? "A OpenRouter recusou a chave do Lunna (status #{status})." :
                                               "Sem créditos na conta da OpenRouter do Lunna.")
      true
    end

    def alert!(model, message)
      setting.update_columns(ai_alert_model: model, ai_alert_message: message.to_s.first(500), ai_alert_at: Time.current)
    rescue StandardError => e
      Rails.logger.error("Ai::Platform.alert!: #{e.class}: #{e.message}")
    end

    def clear_alert! = setting.update_columns(ai_alert_model: nil, ai_alert_message: nil, ai_alert_at: nil)

    # Custo e tokens de uma chamada (pedida com `usage: { include: true }`), por empresa e função.
    def record_usage(company, feature, model, data, ok: true)
      usage = data.is_a?(Hash) ? data["usage"] || {} : {}
      AiUsage.create!(company: company, feature: feature.to_s, model: model.to_s, ok: ok,
                      prompt_tokens: usage["prompt_tokens"], completion_tokens: usage["completion_tokens"],
                      cost_usd: usage["cost"], created_at: Time.current)
    rescue StandardError => e
      Rails.logger.error("Ai::Platform.record_usage: #{e.class}: #{e.message}")
    end

    # Confere na OpenRouter (GET /models, sem custo) se o modelo existe e, quando pedido, se lê ou gera imagem.
    # => nil (ok) ou o motivo.
    def check_model(model, needs_image_input: false, needs_image_output: false, http: nil)
      http ||= Faraday.new { |f| f.options.timeout = 20; f.options.open_timeout = 10 }
      response = http.get(MODELS_URL)
      return "Não deu para consultar a OpenRouter agora (status #{response.status})." unless (200...300).cover?(response.status)

      info = Array(JSON.parse(response.body)["data"]).find { |m| m["id"] == model.to_s.sub(/:online\z/, "") }
      return "O modelo \"#{model}\" não existe (ou saiu) da OpenRouter." unless info

      arch = info["architecture"] || {}
      return "O modelo \"#{model}\" não lê imagens." if needs_image_input && !Array(arch["input_modalities"]).include?("image")
      return "O modelo \"#{model}\" não gera imagens." if needs_image_output && !Array(arch["output_modalities"]).include?("image")

      nil
    rescue Faraday::Error, JSON::ParserError
      "Não deu para consultar a OpenRouter agora."
    end
  end
end
