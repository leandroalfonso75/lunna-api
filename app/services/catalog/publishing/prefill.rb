# "Anunciar / Publicar" (30/11/2026): primeiro rascunho da publicação, com o que o produto já tem (Criar Produto com IA
# ou ficha vinda do ERP): título, preço, EAN de cada variação, descrição, ficha técnica, medidas da embalagem,
# garantia e regulatório. O usuário confere e muda o que quiser só para esta publicação (o produto não muda).
module Catalog
  module Publishing
    module Prefill
      FREE_SHIPPING_FROM = 79.0 # no ML, acima deste preço o frete grátis é obrigatório

      module_function

      def call(product, ctx = Context.new(product))
        price = product.price&.to_f || ctx.slots.filter_map { |s| s[:price] }.first
        title = product.unused_titles.first.presence || Catalog::TitleVariation.strip(product, product.seo_title.presence || product.name)
        eans = ctx.slots.to_h { |s| [ s[:key], s[:gtin] ] }.compact
        {
          "account_id" => ctx.accounts.find { |a| a.status == "active" }&.id || ctx.accounts.first&.id,
          "listings" => [ { "key" => SecureRandom.hex(4), "title" => title.to_s.squish.first(120), "price" => price&.round(2), "type" => "classico", "eans" => eans } ],
          "description" => plain_text(product.description),
          "technical_sheet" => Array(product.technical_sheet),
          "ml_attributes" => {},
          "variation_attributes" => guess_variation_attributes(product),
          "package" => { "width" => product.package_width, "height" => product.package_height, "length" => product.package_length,
                         "weight" => product.weight_gross&.to_f, "extra" => false, "final" => {} },
          "shipping" => { "free" => price.to_f >= FREE_SHIPPING_FROM, "flex" => false, "pickup" => false },
          "warranty" => parse_warranty(product.warranty),
          "regulatory" => { "anvisa" => product.regulatory.to_h["anvisa"].to_s, "anvisa_na" => false, "conama" => product.regulatory.to_h["conama"].to_s, "conama_na" => false },
          # vazio = margem mínima/máxima padrão da empresa (Configurações › Promoções), como na seção Promoções
          "promotion" => { "mode" => "margin", "min_margin_pct" => nil, "max_margin_pct" => nil, "min_price" => nil, "max_price" => nil, "no_automation" => false },
          "quantity_set" => false, "photos" => {}
        }
      end

      # Descrição vinda do ERP pode estar em HTML (o ML só aceita texto simples): parágrafos e itens viram linhas.
      def plain_text(html)
        text = html.to_s
        return text.strip unless text.match?(%r{<[a-z!/][^>]*>}i)

        text = text.gsub(%r{<\s*br\s*/?>}i, "\n").gsub(%r{</\s*(p|div|h\d|tr)\s*>}i, "\n\n").gsub(/<\s*li[^>]*>/i, "\n- ")
        text = Nokogiri::HTML.fragment(text).text
        text.tr("\u00A0", " ").gsub(/[ \t]+/, " ").gsub(/ *\n */, "\n").gsub(/\n{3,}/, "\n\n").strip
      end

      # Cor → COLOR, Voltagem → VOLTAGE, Tamanho → SIZE, Tom → COLOR (o usuário confere na tela depois da categoria)
      AXIS_GUESS = { /\A(cor|cores|tom|tons|tonalidade)\z/i => "COLOR", /\Avoltage(m|ns)?\z/i => "VOLTAGE", /\Atamanhos?\z/i => "SIZE",
                     /\Asabor(es)?\z/i => "FLAVOR", /\Afragr[âa]ncia\z/i => "FRAGRANCE", /\Amodelos?\z/i => "MODEL" }.freeze

      def guess_variation_attributes(product)
        Array(product.variation_axes).to_h do |axis|
          [ axis, AXIS_GUESS.find { |re, _| axis.to_s.strip.match?(re) }&.last ]
        end.compact
      end

      # "12 meses de garantia de fábrica", "Garantia do vendedor: 90 dias", "Sem garantia"
      def parse_warranty(text)
        t = text.to_s.downcase
        return { "type" => nil, "time" => nil, "unit" => "meses" } if t.blank?
        return { "type" => "sem", "time" => nil, "unit" => "meses" } if t.match?(/sem garantia/)

        type = t.match?(/f[áa]brica|fabricante/) ? "fabrica" : "vendedor"
        m = t.match(/(\d+)\s*(dia|m[êe]s|mes|meses|ano)/)
        unit = m && (m[2].start_with?("dia") ? "dias" : m[2].start_with?("ano") ? "anos" : "meses")
        { "type" => type, "time" => m && m[1].to_i, "unit" => unit || "meses" }
      end
    end
  end
end
