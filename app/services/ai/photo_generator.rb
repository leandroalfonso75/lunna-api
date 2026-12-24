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

    # gera, confere e refaz com o motivo da reprovação; devolve a primeira imagem fiel (custo somado das tentativas).
    # Sem imagem fiel, ou com texto impresso que a IA não reproduz (24/12/2026), usa o recorte da foto real sobre um
    # cenário gerado: o produto é a própria foto.
    def faithful_one(refs, index)
      total = 0.0
      reason = nil
      tries = 0
      ATTEMPTS.times do |attempt|
        tries = attempt + 1
        bytes, mime, cost = generate_one(refs, index, reason)
        total += cost.to_f
        result = checker.call(RefImage.new(refs.first, nil), bytes, mime, extra_refs: refs[1, CHECK_REFS - 1], check_copy: false)
        total += result.cost.to_f
        return [ bytes, mime, total.round(6), result.check.merge("tentativa" => tries), tries ] if result.approved

        reason = result.check["motivo"].presence || "o produto ficou diferente da foto real"
        break if result.check["textos_iguais"] == false # texto impresso: a IA não acerta as letras; vai para o recorte
      end
      bytes, mime, cost, check = real_cutout_scene(refs, index, reason)
      total += cost.to_f
      return [ bytes, mime, total.round(6), check, tries ] if bytes

      raise Unfaithful, "#{reason} (custo US$ #{total.round(4)})"
    end

    # Recorte da foto real (rembg, sem custo) sobre cenário gerado sem produto, com sombra de contato; a conferência
    # confirma que a composição ficou natural (2 cenários no máximo). Na cena de fundo branco não há IA: só o recorte.
    def real_cutout_scene(refs, index, reason)
      cut = tools.cutout(reference_bytes(refs.first))
      if index % VARIATIONS.size == 0
        jpg = tools.white(cut)
        return [ jpg, "image/jpeg", 0.0, { "aprovada" => true, "recorte_real" => true, "motivo" => "recorte da foto real em fundo branco (#{reason})" } ]
      end

      cost = 0.0
      2.times do
        bg, bg_mime, c1 = router.image(model, background_prompt(index), [])
        cost += c1.to_f
        spot, c3 = router.json(Platform.vision_model, SPOT_PROMPT, [ "data:#{bg_mime};base64,#{Base64.strict_encode64(bg)}" ])
        cost += c3.to_f
        jpg = tools.scene(cut, bg, base_y: spot["apoio_y"].presence || 0.84, cx: spot["centro_x"].presence || 0.5)
        data, c2 = router.json(Platform.vision_model, NATURAL_PROMPT, [ refs.first, "data:image/jpeg;base64,#{Base64.strict_encode64(jpg)}" ])
        cost += c2.to_f
        next unless data["natural"] == true && data["produto_igual"] != false

        return [ jpg, "image/jpeg", cost, { "aprovada" => true, "recorte_real" => true, "motivo" => "recorte da foto real sobre cenário gerado (#{reason})", "composicao" => data["motivo"] } ]
      end
      # a montagem não ficou natural (ex.: foto real com peças "no ar", de estúdio): produto real em fundo claro de
      # estúdio, que não depende de apoio na cena
      [ tools.white(cut), "image/jpeg", cost, { "aprovada" => true, "recorte_real" => true, "motivo" => "recorte da foto real em fundo de estúdio (#{reason}); a montagem no cenário não ficou natural" } ]
    rescue Catalog::Images::Tools::Error, Catalog::Images::OpenRouter::Error, Faraday::Error => e
      Rails.logger.warn("Ai::PhotoGenerator recorte #{@job.item_id}: #{e.message.to_s.first(200)}")
      return [ nil, nil, cost.to_f, nil ] unless cut

      begin
        [ tools.white(cut), "image/jpeg", cost.to_f, { "aprovada" => true, "recorte_real" => true, "motivo" => "recorte da foto real em fundo de estúdio (#{reason})" } ]
      rescue Catalog::Images::Tools::Error
        [ nil, nil, cost.to_f, nil ]
      end
    end

    # onde o produto toca a superfície no cenário (frações de 0 a 1 da imagem)
    SPOT_PROMPT = <<~TXT.freeze
      Esta é a foto de um cenário vazio. Um produto vai ser apoiado em pé na superfície principal (mesa, bancada ou piso),
      perto do centro. Diga a altura (0 = topo, 1 = base da imagem) da linha onde a base do produto tocaria essa superfície,
      num ponto bem dentro dela (nem na borda da frente nem no fundo), e a posição horizontal do centro do produto.
      Responda só JSON: {"apoio_y":0.8,"centro_x":0.5}
    TXT

    NATURAL_PROMPT = <<~TXT.freeze
      Imagem 1 = foto real do produto. Imagem 2 = o mesmo produto recortado da foto real e colocado num cenário. Responda
      se a imagem 2 parece uma foto natural de anúncio: o produto apoiado de forma plausível (não flutuando), tamanho e
      perspectiva coerentes com o cenário, sombra de contato coerente, sem bordas ou recorte mal feito. Confirme também
      que o produto da imagem 2 é o mesmo da imagem 1. Responda só JSON:
      {"natural":true,"produto_igual":true,"motivo":"frase curta em português"}
    TXT

    def background_prompt(index)
      scene = VARIATIONS[index % VARIATIONS.size].sub(/produto (inteiro|em uso|em destaque)?/, "")
      title = MlItem.find_by(ml_account_id: @job.ml_account_id, item_id: @job.item_id)&.title
      <<~TXT
        Fotografia fotorrealista quadrada (1:1) de um CENÁRIO VAZIO para foto de produto#{title ? " (o produto será: #{title})" : ''}.
        Ambiente: #{scene}. Uma superfície (mesa, bancada ou piso) em primeiro plano, livre e em foco, no terço de baixo,
        onde o produto será apoiado depois no centro; câmera na altura da superfície, ângulo frontal; luz suave e natural.
        NÃO coloque nenhum produto, objeto em destaque, pessoa, mão, texto, logotipo ou marca d'água. Fundo levemente
        desfocado.
      TXT
    end

    def reference_bytes(url)
      if (m = url.to_s.match(%r{\Adata:image/[a-z+]+;base64,(.+)\z}m))
        Base64.decode64(m[1])
      else
        res = http.get(url)
        raise Catalog::Images::Tools::Error, "não consegui baixar a foto de referência (status #{res.status})" unless res.success?

        res.body
      end
    end

    def tools = Catalog::Images::Tools
    def router = @router ||= Catalog::Images::OpenRouter.new(Platform.key!, http: @http)

    def checker
      @checker ||= Catalog::Images::Checker.new(router, Platform.vision_model)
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
