# Textos das artes da galeria do "Criar Produto com IA" (29/11/2026; redação mais vendedora no mesmo dia). Regras:
#   - só dados confirmados: ficha do produto (nome, marca, modelo, categoria, ficha técnica, descrição, garantia,
#     observações do vendedor) e, no kit, os componentes e a variação do alvo; nada de preço, contato, selo ou certificação;
#   - escada característica → utilidade → benefício: título curto de benefício (com uma palavra em destaque entre *),
#     apoio com um fato da ficha e itens curtos com ícone;
#   - medidas e "o que vem no kit" saem direto da ficha/componentes (código); nos demais a IA só escolhe e resume, e o
#     código confere: número que não está nos dados derruba o item (ou o título/apoio); arte com itens de menos é
#     pulada com aviso — nunca se inventa para completar;
#   - os textos são desenhados pelo código (bin/catalog_art.py) e o usuário pode editá-los antes de aprovar.
# Uma arte = { "titulo", "apoio", "itens" => [ { "texto", "detalhe", "icone", "chave" } ], "fontes" }.
module Catalog
  module Images
    class ArtText
      ARTS = {
        "diferencial" => { label: "Principal diferencial", min: 2 },
        "beneficio" => { label: "Benefício prático (chamadas)", min: 2 },
        "acompanha" => { label: "O que acompanha", min: 1 },
        "medidas" => { label: "Medidas", min: 1 },
        "duvidas" => { label: "Tira-dúvidas", min: 3 },
        "sintese" => { label: "Resumo", min: 3 }
      }.freeze
      AI_ARTS = %w[diferencial beneficio acompanha duvidas sintese].freeze
      ICONS = %w[bolt thermostat air check ruler box help power timer drop spa brush star heart settings rotate shield eco
                 palette home face swap light tune speed weight build].freeze
      TITLE_MAX = 44
      SUPPORT_MAX = 80
      TEXT_MAX = 30
      DETAIL_MAX = 48
      MAX_ITEMS = 4
      MEASURE_KEYS = { "altura" => /\baltura\b/i, "largura" => /\blargura\b/i, "comprimento" => /\bcomprimento\b/i,
                       "profundidade" => /\bprofundidade\b/i, "diâmetro" => /\bdi[aâ]metro\b/i, "peso" => /\bpeso\b/i,
                       "capacidade" => /\b(capacidade|volume|conte[uú]do l[ií]quido)\b/i, "cabo" => /\bcabo\b/i }.freeze
      MEASURE_ICONS = { "peso" => "weight", "capacidade" => "drop", "cabo" => "power" }.freeze

      PROMPT = <<~TXT.freeze
        Você é redator de anúncios de marketplace e escreve os textos das artes de uma galeria, em português do Brasil
        correto, com tom vendedor e direto. Use SOMENTE os dados do produto abaixo: não invente características, números,
        benefícios, compatibilidades ou garantias. Sem preço, contato, selo, certificação ou promessas.
        Siga a escada característica → utilidade → benefício. Para cada arte:
        - "titulo": benefício curto e forte (até 44 caracteres), marque UMA palavra de destaque entre asteriscos (*assim*);
        - "apoio": uma frase com um fato confirmado (até 80 caracteres);
        - "itens": de 2 a 4, cada um com "texto" (até 30 caracteres), "detalhe" (até 48) e "icone" (um destes:
          #{ICONS.join(', ')}).
        Artes:
        - "diferencial": o que mais distingue o produto; itens = 2 ou 3 características curtas (detalhe vazio);
        - "beneficio": itens = característica (texto) → o que ela resolve para quem usa (detalhe);
        - "acompanha": itens = cada item que vem na embalagem (só se estiver nos dados);
        - "duvidas": 3 ou 4 fatos decisivos antes de comprar (voltagem, compatibilidade, uso, garantia...): texto = o
          assunto ("Voltagem"), detalhe = a resposta ("127 V");
        - "sintese": resumo final; itens = valor curto em destaque (texto, ex.: "2.100 W") + o que é (detalhe, ex.: "de potência").
        Se não houver dados para uma arte, devolva null nela. Responda só JSON:
        {"diferencial":{"titulo":"","apoio":"","itens":[{"texto":"","detalhe":"","icone":""}],"fontes":[""]},"beneficio":null}
      TXT

      Result = Struct.new(:arts, :warnings, :cost, keyword_init: true)

      # target: a variação (no kit por variação, a dela) — entra nos dados e no título dos itens do kit
      def initialize(product, router: nil, model: nil, variation: nil, kit_items: nil)
        @product = product
        @router = router
        @model = model
        @variation = variation
        @kit_items = kit_items
      end

      def call(keys)
        keys = Array(keys) & ARTS.keys
        arts, warnings, cost = {}, [], nil
        arts["medidas"] = measures_art if keys.include?("medidas")
        arts["acompanha"] = kit_art if keys.include?("acompanha") && kit_items.any?
        ai_keys = (keys & AI_ARTS) - arts.keys
        if ai_keys.any? && @router
          data, cost = @router.json(@model, "#{PROMPT}\nArtes pedidas: #{ai_keys.join(', ')}\n\nDADOS DO PRODUTO:\n#{corpus}", [])
          ai_keys.each { |k| arts[k] = clean(data[k]) }
        end
        keys.each do |k|
          next if arts[k] && arts[k]["itens"].size >= ARTS[k][:min]

          arts.delete(k)
          warnings << "#{ARTS[k][:label]}: faltam dados confirmados na ficha para esta arte (não foi criada)."
        end
        Result.new(arts: arts, warnings: warnings, cost: cost)
      end

      # tudo o que conta como dado confirmado do produto (e da variação do alvo)
      def corpus
        @corpus ||= begin
          lines = []
          lines << "Nome: #{@product.name}" if @product.name.present?
          { "Marca" => @product.brand, "Linha" => @product.line, "Modelo" => @product.model, "Categoria" => @product.category,
            "Garantia" => @product.warranty }.each { |k, v| lines << "#{k}: #{v}" if v.present? }
          lines << "Variação deste conjunto: #{@variation['attrs'].to_h.map { |k, v| "#{k} #{v}" }.join(', ')}" if @variation
          Array(@product.technical_sheet).each { |r| lines << "Ficha · #{r['name']}: #{r['value']}" if r["name"].present? && r["value"].present? }
          lines << "Descrição: #{plain(@product.description).first(3500)}" if @product.description.present?
          lines << "Observações do vendedor: #{@product.notes.first(1000)}" if @product.notes.present?
          kit_items.each { |it| lines << "Item do kit: #{it[:qty]}x #{it[:name]}" }
          lines.join("\n")
        end
      end

      def kit_items = @kit_items || []

      private

      def measures_art
        items = MEASURE_KEYS.filter_map do |key, rx|
          row = Array(@product.technical_sheet).find { |r| r["name"].to_s.match?(rx) && r["value"].present? }
          next unless row
          next if key == "comprimento" && row["name"].to_s.match?(/cabo/i)

          { "chave" => key, "texto" => key.capitalize, "detalhe" => row["value"].to_s.strip.first(DETAIL_MAX), "icone" => MEASURE_ICONS.fetch(key, "ruler") }
        end.uniq { |i| i["chave"] }.first(MAX_ITEMS)
        { "titulo" => "Medidas do *produto*", "apoio" => "", "itens" => items, "fontes" => [ "ficha técnica" ] }
      end

      def kit_art
        items = kit_items.first(MAX_ITEMS).map { |i| { "texto" => short(i[:name], 46), "detalhe" => "#{i[:qty]}x", "icone" => "box", "sku" => i[:sku] } }
        { "titulo" => "O que vem no *kit*", "apoio" => "", "itens" => items, "fontes" => [ "componentes do kit" ] }
      end

      # confere com os dados: número que não aparece derruba o item (ou o título/apoio); corta no tamanho máximo
      def clean(art)
        return nil unless art.is_a?(Hash)

        title = art["titulo"].to_s.strip
        return nil if title.blank? || title.size > TITLE_MAX + 4 || !numbers_ok?(title)

        support = art["apoio"].to_s.strip
        support = "" unless support.size <= SUPPORT_MAX + 10 && numbers_ok?(support)
        items = Array(art["itens"]).filter_map do |it|
          next unless it.is_a?(Hash)

          t, d = it["texto"].to_s.strip, it["detalhe"].to_s.strip
          next if t.blank? || t.size > TEXT_MAX + 6 || d.size > DETAIL_MAX + 8 || !numbers_ok?(t) || !numbers_ok?(d)

          { "texto" => t, "detalhe" => d, "icone" => ICONS.include?(it["icone"]) ? it["icone"] : "check" }
        end.first(MAX_ITEMS)
        { "titulo" => title, "apoio" => support, "itens" => items, "fontes" => Array(art["fontes"]).map(&:to_s).first(6) }
      end

      def numbers_ok?(text)
        text.scan(/\d+(?:[.,]\d+)*/).all? { |n| known_numbers.include?(norm(n)) }
      end

      def known_numbers = @known_numbers ||= corpus.scan(/\d+(?:[.,]\d+)*/).map { |n| norm(n) }.to_set

      def norm(n) = n.delete(".").tr(",", ".").sub(/\.0+\z/, "")

      # corta na palavra; nunca deixa número ou palavra pela metade
      def short(text, max)
        return text if text.size <= max

        text.first(max + 1).sub(/\s+\S*\z/, "").sub(/\s+(com|de|da|do|e|para|em|no|na)\z/i, "")
      end

      def plain(html) = ActionController::Base.helpers.strip_tags(html.to_s).gsub(/\s+/, " ").strip
    end
  end
end
