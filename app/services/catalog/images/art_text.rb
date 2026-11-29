# Textos das artes da galeria do "Criar Produto com IA" (29/11/2026). Regras do projeto:
#   - só dados confirmados da ficha (nome, marca, modelo, categoria, ficha técnica, descrição, garantia, observações do
#     vendedor e, no kit, os componentes): nada de preço, contato, selo ou certificação;
#   - medidas e "o que vem no kit" saem direto da ficha (código); os demais textos a IA só ESCOLHE e resume a partir da
#     ficha, e o código confere: número que não está na ficha derruba a linha; arte sem linhas suficientes é pulada com
#     aviso (nunca se inventa para completar);
#   - os textos são desenhados pelo código (bin/catalog_art.py) e o usuário pode editá-los antes de aprovar.
module Catalog
  module Images
    class ArtText
      ARTS = {
        "diferencial" => { label: "Principal diferencial", min: 2 },
        "medidas" => { label: "Medidas", min: 1 },
        "beneficio" => { label: "Benefício prático", min: 2 },
        "acompanha" => { label: "O que acompanha", min: 1 },
        "duvidas" => { label: "Tira-dúvidas", min: 2 },
        "sintese" => { label: "Resumo", min: 3 }
      }.freeze
      AI_ARTS = %w[diferencial beneficio acompanha duvidas sintese].freeze
      TITLE_MAX = 34
      LINE_MAX = 42
      MAX_LINES = 4
      MEASURE_KEYS = { "altura" => /\baltura\b/i, "largura" => /\blargura\b/i, "comprimento" => /\bcomprimento\b/i,
                       "profundidade" => /\bprofundidade\b/i, "diâmetro" => /\bdi[aâ]metro\b/i, "peso" => /\bpeso\b/i,
                       "capacidade" => /\b(capacidade|volume|conte[uú]do l[ií]quido)\b/i, "cabo" => /\b(comprimento do )?cabo\b/i }.freeze
      CONTENT_KEYS = /(itens inclusos|conte[uú]do da embalagem|acompanha|acess[oó]rios inclu[ií]dos|vem com)/i

      PROMPT = <<~TXT.freeze
        Você escreve os textos curtos das artes de uma galeria de anúncio de marketplace, em português do Brasil correto.
        Use SOMENTE os dados do produto abaixo. Não invente nada: nem características, nem números, nem benefícios que não
        estejam escritos nos dados. Sem preço, contato, selo, certificação, superlativos vazios ou promessas.
        Para cada arte, um título (até 34 caracteres) e de 2 a 4 linhas (até 42 caracteres cada), e as fontes usadas
        (bem curtas, ex.: "descrição", "ficha: Potência", "itens do kit").
        Artes: "diferencial" (o que mais distingue o produto), "beneficio" (o que ele resolve no uso, com base nas
        características), "acompanha" (itens que vêm na embalagem, só se estiverem nos dados), "duvidas" (respostas
        objetivas a dúvidas comuns: voltagem, compatibilidade, uso, garantia — só o que estiver nos dados), "sintese"
        (resumo com 3 ou 4 pontos principais). Se não houver dados para uma arte, devolva null nela.
        Responda só JSON: {"diferencial":{"titulo":"","linhas":[""],"fontes":[""]},"beneficio":null,...}
      TXT

      Result = Struct.new(:arts, :warnings, :cost, keyword_init: true)

      def initialize(product, router: nil, model: nil)
        @product = product
        @router = router
        @model = model
      end

      def call(keys)
        keys = Array(keys) & ARTS.keys
        arts, warnings, cost = {}, [], nil
        keys.each do |k|
          case k
          when "medidas" then arts[k] = measures_art
          when "acompanha" then arts[k] = kit_art if @product.kind == "kit"
          end
        end
        ai_keys = keys & AI_ARTS
        ai_keys -= [ "acompanha" ] if arts["acompanha"]
        if ai_keys.any? && @router
          data, cost = @router.json(@model, "#{PROMPT}\nArtes pedidas: #{ai_keys.join(', ')}\n\nDADOS DO PRODUTO:\n#{corpus}", [])
          ai_keys.each { |k| arts[k] = clean(k, data[k]) }
        end
        keys.each do |k|
          art = arts[k]
          next if art && art["linhas"].size >= ARTS[k][:min]

          arts.delete(k)
          warnings << "#{ARTS[k][:label]}: faltam dados confirmados na ficha para esta arte (não foi criada)."
        end
        Result.new(arts: arts, warnings: warnings, cost: cost)
      end

      # tudo o que conta como dado confirmado do produto
      def corpus
        @corpus ||= begin
          lines = []
          lines << "Nome: #{@product.name}" if @product.name.present?
          { "Marca" => @product.brand, "Linha" => @product.line, "Modelo" => @product.model, "Categoria" => @product.category,
            "Garantia" => @product.warranty }.each { |k, v| lines << "#{k}: #{v}" if v.present? }
          Array(@product.technical_sheet).each { |r| lines << "Ficha · #{r['name']}: #{r['value']}" if r["name"].present? && r["value"].present? }
          lines << "Descrição: #{plain(@product.description).first(3000)}" if @product.description.present?
          lines << "Observações do vendedor: #{@product.notes.first(1000)}" if @product.notes.present?
          kit_items.each { |it| lines << "Item do kit: #{it[:qty]}x #{it[:name]}" }
          lines.join("\n")
        end
      end

      private

      def measures_art
        lines = MEASURE_KEYS.filter_map do |label, rx|
          row = Array(@product.technical_sheet).find { |r| r["name"].to_s.match?(rx) && r["value"].present? }
          next unless row
          next if label == "comprimento" && row["name"].to_s.match?(/cabo/i)

          "#{label.capitalize}: #{row['value'].to_s.strip}".first(LINE_MAX)
        end.uniq.first(MAX_LINES)
        { "titulo" => "Medidas do produto", "linhas" => lines, "fontes" => [ "ficha técnica" ] }
      end

      def kit_items
        return [] unless @product.kind == "kit"

        info = @product.company.olist_products.where(sku: @product.component_skus).pluck(:sku, :description).to_h
        comps = @product.kit_with_variations ? Array(@product.common_components) : Array(@product.kit_components)
        comps.filter_map { |c| { qty: c["quantity"].to_f.then { |q| q == q.to_i ? q.to_i : q }, name: info[c["sku"]] || c["sku"] } if c["sku"].present? }
      end

      def kit_art
        items = kit_items
        return nil if items.empty?

        { "titulo" => "O que vem no kit", "linhas" => items.map { |i| short("#{i[:qty]}x #{i[:name]}", 60) }.first(MAX_LINES), "fontes" => [ "componentes do kit" ] }
      end

      # confere com a ficha: número que não aparece nos dados derruba a linha
      def clean(_key, art)
        return nil unless art.is_a?(Hash)

        title = art["titulo"].to_s.strip.first(TITLE_MAX)
        lines = Array(art["linhas"]).map { |l| l.to_s.strip }.compact_blank.select { |l| l.size <= LINE_MAX && numbers_ok?(l) }.first(MAX_LINES)
        return nil if title.blank? || !numbers_ok?(title)

        { "titulo" => title, "linhas" => lines, "fontes" => Array(art["fontes"]).map(&:to_s).first(6) }
      end

      def numbers_ok?(text)
        text.scan(/\d+(?:[.,]\d+)*/).all? { |n| known_numbers.include?(norm(n)) }
      end

      def known_numbers = @known_numbers ||= corpus.scan(/\d+(?:[.,]\d+)*/).map { |n| norm(n) }.to_set

      def norm(n) = n.delete(".").tr(",", ".").sub(/\.0+\z/, "")

      # corta na palavra (o desenho quebra a linha); nunca deixa número ou palavra pela metade
      def short(text, max)
        return text if text.size <= max

        text.first(max + 1).sub(/\s+\S*\z/, "").sub(/\s+(com|de|da|do|e|para|em|no|na)\z/i, "")
      end

      def plain(html) = ActionController::Base.helpers.strip_tags(html.to_s).gsub(/\s+/, " ").strip
    end
  end
end
