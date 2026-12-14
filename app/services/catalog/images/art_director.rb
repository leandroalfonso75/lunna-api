# Diretor de arte das artes v3 do "Criar Produto com IA" (29/11/2026). Um modelo forte (Claude Sonnet pela OpenRouter)
# recebe os dados CONFIRMADOS do produto e as fotos reais e projeta a galeria: para cada imagem, o molde, os textos e
# o que mostrar (lupas, chamadas, números, comparação entre variações, régua). O Lunna desenha (bin/catalog_art3.py):
# o produto é sempre o recorte real e o texto é sempre desenhado por código.
# Regras do projeto conferidas aqui no código: número que não está nos dados derruba o texto; tamanho máximo de cada
# campo; molde que exige um dado ausente é descartado com aviso. Sem pessoas nas artes (aguarda aprovação do dono).
module Catalog
  module Images
    class ArtDirector
      TEMPLATES = %w[hero cards callouts zoom numbers compare measures whats_in person].freeze
      MAX_PEOPLE = 2 # artes com pessoa gerada pela IA por galeria (aprovado pelo dono em 30/11/2026)
      LIMITS = { "overline" => 32, "title" => 46, "subtitle" => 90, "tag" => 22, "item_title" => 34, "item_text" => 60,
                 "value" => 12, "label" => 28 }.freeze

      PROMPT = <<~TXT.freeze
        Você é diretor de arte de anúncios de marketplace (padrão de e-commerce premium) e projeta a galeria de imagens com
        texto deste produto. As imagens anexadas são o produto REAL (recorte) — ele aparece em todas as artes.
        Regras: use SOMENTE os dados do produto abaixo (não invente características, números, compatibilidade, garantia,
        selos ou certificações); sem preço, contato, links; português do Brasil correto; tom vendedor, frases curtas;
        {pessoas}
        Se houver 2 ou mais variações com foto, uma das páginas DEVE ser "compare".
        Respeite os tamanhos: textos de itens com até 60 caracteres, frases completas.
        Projete de #{"{n}"} páginas, cada uma com UM destes moldes (varie; não repita molde, exceto "cards"):
        - "hero": abertura com título forte de benefício; "tags" = 2 ou 3 selos curtos;
        - "cards": 3 ou 4 cartões ("items": title + text + icon) — característica e o que ela resolve;
        - "callouts": 2 a 4 chamadas apontando para PARTES visíveis do produto ("callouts": part = a parte na foto,
          em poucas palavras; title; text);
        - "zoom": 2 lupas em detalhes visíveis ("zooms": part, title, text);
        - "numbers": 3 a 6 números em destaque ("numbers": value curto como "2.100 W", label curto);
        - "compare": comparação entre variações (só se houver 2 ou mais variações com foto) ("compare": variation_key +
          items com 1 a 3 frases curtas sobre aquela variação, só com dados);
        - "measures": régua com a medida principal ("measure": value, orientation "h" ou "v") + até 3 "numbers";
          só se houver medida nos dados;
        - "whats_in": o que vem na caixa / no kit (só se os itens estiverem nos dados).
        {molde_pessoa}
        Texto (14/12/2026): curto, concreto e legível no celular; fale do produto com os dados dele (material, medida,
        quantidade, uso), nada de frase pronta de propaganda. PROIBIDO: "feito para", "pensado para", "cada detalhe",
        "eleve", "transforme", "descubra", "perfeito para", "o melhor", "sem igual", "seu dia a dia", exclamações e
        palavras em inglês que não estejam nos dados. Cada página com um título de assunto diferente (não repita a mesma
        ideia). Prefira números e fatos ("20 presilhas de 3 cm", "fecho de metal tic tac").
        Em todas: "overline" (2 a 4 palavras, assunto da página), "title" (até 46 caracteres, benefício), "accent" (UMA
        palavra do título para ficar na cor de destaque, ou "line2" para a 2ª linha), "subtitle" opcional (um fato).
        Ícones possíveis: #{"{icons}"}.
        Responda só JSON: {"pages":[{"template":"","overline":"","title":"","accent":"","subtitle":"","tags":[],
        "items":[{"title":"","text":"","icon":""}],"numbers":[{"value":"","label":""}],"callouts":[{"part":"","title":"","text":""}],
        "zooms":[{"part":"","title":"","text":""}],"measure":{"value":"","orientation":"h"},"compare":[{"variation_key":"","items":[""]}],
        "person":{"kind":"uso","scene":"","shows_product":true,"labels":["",""]}}]}
      TXT

      REVIEW = <<~TXT.freeze
        Você revisa, como diretor de arte, uma arte de anúncio de marketplace já desenhada (imagem anexada) e o projeto dela
        (JSON abaixo). Avalie: hierarquia e legibilidade no celular, equilíbrio, produto em destaque, texto apertado ou
        cortado, excesso de texto, repetição. Se estiver boa, responda {"ok":true}. Se não, devolva o projeto corrigido
        no MESMO formato e com os MESMOS dados (pode encurtar, trocar a palavra de destaque, reduzir itens, trocar o molde
        por outro da lista), sem inventar nada: {"ok":false,"motivos":["..."],"page":{...}}. Responda só JSON.
      TXT

      Result = Struct.new(:pages, :warnings, :cost, :failure, keyword_init: true)

      MAX_TOKENS = 12_000
      SHORTER = "IMPORTANTE: responda com no máximo {n} páginas e, em cada página, SÓ os campos que o molde dela usa " \
                "(omita os campos vazios). Textos curtos. Só o JSON, sem comentários.".freeze

      PEOPLE_OFF = "NUNCA proponha pessoas nas imagens."
      PEOPLE_ON = "OBRIGATÓRIO: inclua 1 ou 2 páginas com pessoa (molde \"person\"), as que mais despertam desejo: alguém " \
                  "usando/segurando o produto e, para maquiagem/cuidados com resultado descrito nos dados, um antes e depois."
      PERSON_TEMPLATE = <<~TXT.freeze
        - "person": foto de uma pessoa adulta comum (gerada por IA, nunca uma pessoa famosa) — "person": kind "uso" (usando
          ou segurando o produto; shows_product true se o produto aparece na mão) ou "antes_depois" (rosto/cabelo dividido ao
          meio sem e com o resultado; labels = 2 rótulos curtos, ex.: "Sem base", "Com base"); "scene" = a cena em uma frase
          (onde, fazendo o quê, luz), sem texto na imagem. Título curto de desejo; tags opcionais.
      TXT

      def initialize(product, router:, model:, corpus:, variations:, kit: false, people: false)
        @people = people
        @product = product
        @router = router
        @model = model
        @corpus = corpus
        @variations = variations # [ { key:, label: } ] com foto real
        @kit = kit
      end

      # => Result(pages: [page], warnings:, cost:)
      def plan(cutout_png, topics:, count: 6)
        prompt = PROMPT.sub("{n}", count.to_s).sub("{icons}", ArtText::ICONS.join(", "))
                       .sub("{pessoas}", @people ? PEOPLE_ON : PEOPLE_OFF).sub("{molde_pessoa}", @people ? PERSON_TEMPLATE : "")
        extra = []
        extra << "Variações com foto: #{@variations.map { |v| "#{v[:key]} = #{v[:label]}" }.join('; ')}" if @variations.size >= 2
        extra << "É um KIT: o recorte mostra todos os itens juntos." if @kit
        extra << "Assuntos que o vendedor quer cobrir: #{topics.join(', ')}" if topics.any?
        ask = "#{prompt}\n#{extra.join("\n")}\n\nDADOS DO PRODUTO:\n#{@corpus}"
        data, cost = @router.json(@model, ask, [ png_url(cutout_png) ], max_tokens: MAX_TOKENS)
        # 14/12/2026 (erro em produção): a resposta veio cortada no limite de tamanho e nenhuma arte saiu. Pede de novo,
        # mais curta: só os campos usados por cada molde, menos páginas.
        if Array(data["pages"]).empty?
          short = [ count - 1, 1 ].max
          retry_ask = "#{ask}\n\n#{SHORTER.sub('{n}', short.to_s)}"
          data, cost2 = @router.json(@model, retry_ask, [ png_url(cutout_png) ], max_tokens: MAX_TOKENS)
          cost = cost.to_f + cost2.to_f
        end
        @failure = data["_cortada"] ? :cortada : (Array(data["pages"]).empty? ? :vazia : nil)
        warnings = []
        pages = Array(data["pages"]).filter_map do |pg|
          clean = sanitize(pg)
          clean || (warnings << "Uma arte proposta (#{pg.is_a?(Hash) ? pg['template'] : '?'}) foi descartada: faltaram dados confirmados." && nil)
        end
        people = 0
        pages = pages.select { |pg| pg["template"] != "person" || (people += 1) <= MAX_PEOPLE }
        failure = @failure || (pages.empty? ? :descartadas : nil)
        Result.new(pages: pages.first(count), warnings: warnings, cost: cost, failure: failure)
      end

      # => [page revisada ou nil, motivos, custo]
      def review(page, jpg, problems)
        note = problems.any? ? "\nProblemas medidos pelo Lunna nesta arte: #{problems.join('; ')}" : ""
        data, cost = @router.json(@model, "#{REVIEW}#{note}\n\nPROJETO:\n#{page.except('locate').to_json}\n\nDADOS DO PRODUTO:\n#{@corpus.first(2500)}",
                                  [ "data:image/jpeg;base64,#{Base64.strict_encode64(jpg)}" ], max_tokens: 3000)
        return [ nil, [], cost ] if data["ok"] == true || !data["page"].is_a?(Hash)

        revised = sanitize(data["page"])
        [ revised, Array(data["motivos"]).map(&:to_s).first(4), cost ]
      end

      # Confere o projeto de uma página com os dados: número fora dos dados derruba o texto; corta no tamanho; molde sem
      # o dado que precisa é descartado (nil).
      def sanitize(pg)
        return nil unless pg.is_a?(Hash) && TEMPLATES.include?(pg["template"])
        return nil if pg["template"] == "person" && !@people

        t = pg["template"]
        title = txt(pg["title"], "title")
        return nil if title.blank?

        page = { "template" => t, "overline" => txt(pg["overline"], "overline"), "title" => title,
                 "accent" => pg["accent"].to_s.strip.first(30), "subtitle" => txt(pg["subtitle"], "subtitle") }
        page["tags"] = Array(pg["tags"]).filter_map { |x| txt(x, "tag") }.first(3)
        page["items"] = Array(pg["items"]).filter_map do |it|
          next unless it.is_a?(Hash) && (ti = txt(it["title"], "item_title"))

          { "title" => ti, "text" => txt(it["text"], "item_text").to_s, "icon" => ArtText::ICONS.include?(it["icon"]) ? it["icon"] : "check" }
        end.first(4)
        page["numbers"] = Array(pg["numbers"]).filter_map do |n|
          next unless n.is_a?(Hash) && (v = txt(n["value"], "value"))

          { "value" => v, "label" => txt(n["label"], "label").to_s }
        end.first(6)
        page["callouts"] = parts_list(pg["callouts"])
        page["zooms"] = parts_list(pg["zooms"]).first(2)
        if (m = pg["measure"]).is_a?(Hash) && (v = txt(m["value"], "value"))
          page["measure"] = { "value" => v, "orientation" => m["orientation"] == "v" ? "v" : "h" }
        end
        keys = @variations.map { |v| v[:key] }
        page["compare"] = Array(pg["compare"]).filter_map do |cmp|
          next unless cmp.is_a?(Hash) && keys.include?(cmp["variation_key"])

          { "variation_key" => cmp["variation_key"], "items" => Array(cmp["items"]).filter_map { |x| txt(x, "item_text") }.first(3) }
        end.uniq { |cmp| cmp["variation_key"] }.first(3)
        if t == "person"
          pr = pg["person"].is_a?(Hash) ? pg["person"] : {}
          scene = pr["scene"].to_s.strip.first(300)
          return nil if scene.blank?

          kind = pr["kind"] == "antes_depois" ? "antes_depois" : "uso"
          page["person"] = { "kind" => kind, "scene" => scene, "shows_product" => kind == "uso" && pr["shows_product"] != false,
                             "labels" => Array(pr["labels"]).filter_map { |x| txt(x, "tag") }.first(2) }
          return nil if kind == "antes_depois" && page["person"]["labels"].size < 2
        end
        required = { "cards" => -> { page["items"].size >= 2 }, "callouts" => -> { page["callouts"].size >= 2 },
                     "zoom" => -> { page["zooms"].size >= 1 }, "numbers" => -> { page["numbers"].size >= 2 },
                     "compare" => -> { page["compare"].size >= 2 }, "measures" => -> { page["measure"].present? },
                     "whats_in" => -> { @kit || page["items"].size >= 2 } }
        return nil if required[t] && !required[t].call

        page
      end

      private

      def parts_list(list)
        Array(list).filter_map do |c|
          next unless c.is_a?(Hash) && (ti = txt(c["title"], "item_title"))

          { "part" => c["part"].to_s.strip.first(60).presence || ti, "title" => ti, "text" => txt(c["text"], "item_text").to_s }
        end.first(4)
      end

      def txt(value, kind)
        s = value.to_s.strip.gsub(/\s+/, " ")
        return nil if s.blank? || !numbers_ok?(s)

        s.size <= (LIMITS[kind] * 1.25).ceil ? s : nil # longo demais: sai inteiro (nunca frase cortada no meio)
      end

      def numbers_ok?(text) = text.scan(/\d+(?:[.,]\d+)*/).all? { |n| known.include?(norm(n)) }
      def known = @known ||= @corpus.scan(/\d+(?:[.,]\d+)*/).map { |n| norm(n) }.to_set
      def norm(n) = n.delete(".").tr(",", ".").sub(/\.0+\z/, "")
      def png_url(jpg) = "data:image/jpeg;base64,#{Base64.strict_encode64(jpg)}" # miniatura JPG do recorte
    end
  end
end
