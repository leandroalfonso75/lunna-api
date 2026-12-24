# Curva ABC > Fotos (pedido do usuário em 04/11/2026): gera imagens novas do anúncio pela OpenRouter (modelo de
# imagem da empresa, `companies.ai_image_model`), usando como referência as fotos do próprio anúncio escolhidas e as
# anexadas pelo usuário. Uma chamada por imagem, cada uma pedindo uma cena/ângulo diferente. Não publica nada.
module Ai
  class PhotoGenerator
    URL = "https://openrouter.ai/api/v1/chat/completions"
    CONFIG_ERROR = Ai::Platform::UNAVAILABLE
    MAX_REFERENCES = 10
    # 24/12/2026 (pedido do dono): cada imagem passa pela conferência de fidelidade; reprovada, refaz até 2 vezes com o
    # motivo; sem uma imagem fiel, a imagem não é entregue e o crédito volta.
    ATTEMPTS = 3
    CHECK_REFS = 4

    class Unfaithful < StandardError; end
    VARIATIONS = [
      "foto principal em fundo branco puro, produto inteiro e centralizado, iluminação de estúdio suave",
      "produto em uso, num ambiente real e bonito que combine com quem compra este produto",
      "detalhe aproximado (close) mostrando acabamento, textura e qualidade do produto",
      "produto de outro ângulo (lateral ou três quartos), fundo neutro claro",
      "composição mostrando o conteúdo da embalagem/kit, todos os itens organizados sobre fundo claro",
      "cena de estilo de vida com o produto em destaque, luz natural"
    ].freeze

    class Error < StandardError; end

    def self.call(job, client: nil, http: nil) = new(job, client: client, http: http).call

    def initialize(job, client: nil, http: nil)
      @job = job
      @company = job.ml_account.company
      @client = client
      @http = http
    end

    def call
      raise Error, CONFIG_ERROR unless Platform.configured?

      refs = reference_urls
      raise Error, "Escolha ao menos uma foto de referência (do anúncio ou anexada)." if refs.empty?

      start = @job.generated.size
      failed = 0
      (start...@job.count).each do |i|
        # créditos para imagens com IA (22/12/2026): 1 por imagem gerada; falha técnica devolve; sem créditos, para aqui.
        # Sem imagem fiel depois das tentativas (24/12/2026), o crédito também volta.
        bytes, mime, cost, check, attempts = Credits::Ledger.charge(@company, description: "Imagem com IA: anúncio #{@job.item_id} (foto #{i + 1})", ref: @job, user: @job.user) do
          faithful_one(refs, i)
        end
        @job.photos.create!(kind: "gerada", position: i, mime: mime, data: bytes, cost_usd: cost, model: model, check: check, attempts: attempts)
      rescue Unfaithful => e
        failed += 1
        Rails.logger.warn("Ai::PhotoGenerator #{@job.item_id}: sem imagem fiel (#{e.message.to_s.first(200)})")
      end
      return if failed.zero?

      raise Error, "#{failed == 1 ? 'Uma imagem não foi entregue' : "#{failed} imagens não foram entregues"}: a IA não conseguiu manter o produto " \
                   "idêntico às fotos de referência em #{ATTEMPTS} tentativas, e o crédito voltou. Tente outras fotos de referência " \
                   "(produto inteiro, de frente e com os acessórios) ou uma orientação mais simples."
    end

    private

    # o modelo gravado no pedido (o da empresa no momento do pedido, ou um escolhido para comparação)
    # modelo de imagens da IA única do Lunna (Painel do Lunna); o do pedido, se veio
    def model = @job.model.presence || Platform.image_model

    def reference_urls
      (Array(@job.reference_urls) + @job.uploaded_references.map(&:data_url)).first(MAX_REFERENCES)
    end

    RefImage = Struct.new(:data_url, :data)

    # gera, confere e refaz com o motivo da reprovação; devolve a primeira imagem fiel (custo somado das tentativas)
    def faithful_one(refs, index)
      total = 0.0
      reason = nil
      ATTEMPTS.times do |attempt|
        bytes, mime, cost = generate_one(refs, index, reason)
        total += cost.to_f
        result = checker.call(RefImage.new(refs.first, nil), bytes, mime, extra_refs: refs[1, CHECK_REFS - 1], check_copy: false)
        total += result.cost.to_f
        return [ bytes, mime, total.round(6), result.check.merge("tentativa" => attempt + 1), attempt + 1 ] if result.approved

        reason = result.check["motivo"].presence || "o produto ficou diferente da foto real"
      end
      raise Unfaithful, "#{reason} (custo US$ #{total.round(4)})"
    end

    def checker
      @checker ||= Catalog::Images::Checker.new(Catalog::Images::OpenRouter.new(Platform.key!, http: @http), Platform.vision_model)
    end

    # 14/12/2026 (pedido do dono): imagens inéditas — as anexadas são só a referência do produto; cada imagem sorteia
    # ângulo, luz e composição; imagens excluídas viram "evite" para as novas (cena e direção delas).
    def prompt(index, retry_reason = nil)
      rejected = @job.generated.select(&:rejected_at).map { |p| VARIATIONS[p.position % VARIATIONS.size] }
      scene = (VARIATIONS.rotate(index % VARIATIONS.size) - rejected).first || VARIATIONS[index % VARIATIONS.size]
      v = Catalog::Images::Gallery.variety
      extra = @job.instructions.present? ? "\nPedido do vendedor (siga sem mudar o produto): #{@job.instructions}" : ""
      avoid = rejected.any? ? "\nEVITE estas propostas, que o vendedor excluiu (faça algo claramente diferente): #{rejected.uniq.join(' | ')}" : ""
      refs = reference_urls.size
      Catalog::Images::Fidelity::HEAD + Catalog::Images::Fidelity.references_note(refs) + Catalog::Images::Fidelity.retry_note(retry_reason) + <<~TXT + Catalog::Images::Fidelity::TAIL
        Crie UMA foto de produto para um anúncio do Mercado Livre (imagem #{index + 1} de #{@job.count}), com cenário
        novo: não copie das imagens anexadas o fundo, a pessoa, a pose nem a composição (só o produto é copiado, fiel).
        Cena desta imagem: #{scene}.
        Direção: #{v[:angle]}; #{v[:light]}; #{v[:composition]}.#{avoid}
        Regras do Mercado Livre: sem textos, sem logotipos extras, sem marcas d'água, sem bordas, sem preço; formato
        quadrado (1:1), alta resolução, produto nítido ocupando boa parte da imagem.#{extra}
      TXT
    end

    def generate_one(refs, index, retry_reason = nil)
      content = [ { type: "text", text: prompt(index, retry_reason) } ] + refs.map { |u| { type: "image_url", image_url: { url: u } } }
      # usage.include: a OpenRouter devolve o custo da chamada (US$), guardado em cada imagem
      body = { model: model, modalities: %w[image text], messages: [ { role: "user", content: content } ], usage: { include: true } }
      response = http.post(URL) do |req|
        req.headers["Authorization"] = "Bearer #{Platform.key!}"
        req.headers["Content-Type"] = "application/json"
        req.headers["X-Title"] = "Lunna"
        req.body = body.to_json
      end
      unless (200...300).cover?(response.status)
        raise Error, Platform::UNAVAILABLE if Platform.unavailable_response?(response.status, response.body, model)

        raise Error, error_message(response.status)
      end

      data = JSON.parse(response.body)
      url = data.dig("choices", 0, "message", "images", 0, "image_url", "url").to_s
      match = url.match(%r{\Adata:(image/[a-z+]+);base64,(.+)\z}m)
      raise Error, "A OpenRouter não devolveu imagem (o modelo \"#{model}\" gera imagens?)." unless match

      [ Base64.decode64(match[2]), match[1], data.dig("usage", "cost") ]
    end

    def error_message(status)
      case status
      when 400 then "A OpenRouter não aceitou o pedido de imagem (status 400)."
      when 429 then "A OpenRouter está limitando os pedidos agora; tente de novo em instantes."
      else "A OpenRouter não respondeu (status #{status})."
      end
    end

    def http
      @http ||= Faraday.new { |f| f.options.timeout = 180 }
    end
  end
end
