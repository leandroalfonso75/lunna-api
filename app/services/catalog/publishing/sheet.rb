# "Anunciar / Publicar" › planilha de anúncios (30/11/2026), para muitos anúncios ou muitas variações:
#   "Baixar modelo de planilha de anúncios": .xlsx já preenchido com o produto — uma linha por anúncio × variação, com
#     Anúncio (número), Título, Preço, Tipo de anúncio, Variação e SKU (só referência, em cinza) e EAN;
#   "Fazer upload da planilha de anúncios": lê, confere linha a linha e devolve a prévia (com os erros de cada linha)
#     e os anúncios prontos para a tabela. Não grava nada: a tela aplica e o rascunho é salvo depois.
module Catalog
  module Publishing
    module Sheet
      ACCOUNT_SKU = "SKU nesta conta (não obrigatório)".freeze
      # 15/12/2026: "SKU nesta conta" — o SKU de cada variação na conta deste anúncio (vazio = o SKU do produto)
      HEADERS = [ "Anúncio", "Título", "Preço", "Tipo de anúncio", "Variação", "SKU", ACCOUNT_SKU, "EAN (não obrigatório)" ].freeze
      OPTIONAL = [ "Variação", ACCOUNT_SKU ].freeze
      TYPES = { "classico" => "Clássico", "premium" => "Premium" }.freeze
      MAX_ROWS = 2000

      module_function

      def template(pub, ctx, quantity: nil)
        listings = pub.listings.presence || [ {} ]
        listings += Array.new([ quantity.to_i - listings.size, 0 ].max) { {} } if quantity
        rows = [ HEADERS ]
        over = pub.data.to_h["skus"].to_h
        base = CatalogPublication.slots(ctx.product)
        listings.each_with_index do |l, i|
          base.each do |s|
            rows << [ i + 1, l["title"].to_s, l["price"] ? l["price"].to_f : "", TYPES.fetch(l["type"].to_s, "Clássico"),
                      s[:name].to_s.presence || "Produto (sem variações)", s[:sku].to_s, over[s[:key]].to_s, l.dig("eans", s[:key]).to_s ]
          end
        end
        Catalog::Xlsx.write([
          { name: "Anúncios", rows: rows, header: true, widths: [ 10, 62, 12, 17, 28, 18, 24, 18 ],
            styles: ->(_r, c) { [ 4, 5 ].include?(c) ? Catalog::Xlsx::STYLE_REFERENCE : nil },
            lists: [ { col: 3, values: TYPES.values, from: 2, to: [ rows.size + 200, 1000 ].max } ] },
          { name: "Instruções", rows: instructions(pub, ctx), widths: [ 110 ], styles: ->(_r, _c) { Catalog::Xlsx::STYLE_WRAP } }
        ])
      end

      def instructions(pub, ctx)
        max = (pub.data.dig("category", "max_title_length").presence || Checks::TITLE_MAX).to_i.clamp(1, Checks::TITLE_MAX)
        [
          [ "Planilha de anúncios — #{ctx.product.name}" ],
          [ "Uma linha por anúncio e por variação. As linhas com o mesmo número em \"Anúncio\" formam um anúncio só (com todas as variações)." ],
          [ "Título, Preço e Tipo de anúncio valem para o anúncio inteiro: preencha na primeira linha do anúncio (nas outras pode repetir ou deixar em branco)." ],
          [ "Título: até #{max} caracteres, contando espaços. Um título diferente do outro (o Mercado Livre inativa anúncios duplicados)." ],
          [ "Preço: em reais, com vírgula ou ponto (ex.: 129,90). Tipo de anúncio: Clássico ou Premium." ],
          [ "Variação e SKU são só referência (não mude): identificam a variação de cada linha. EAN (não obrigatório): um por variação, com 8, 12, 13 ou 14 dígitos." ],
          [ "SKU nesta conta (não obrigatório): o SKU de cada variação na conta deste anúncio, se for diferente do SKU do produto. Vale para todos os anúncios desta publicação; em branco, vai o SKU do produto." ],
          [ "Para mais anúncios, copie o bloco de linhas de um anúncio e troque o número em \"Anúncio\"." ],
          [ "Depois, use \"Fazer upload da planilha de anúncios\": o Lunna confere cada linha e mostra os erros antes de preencher a tabela." ]
        ]
      end

      # => { rows: [{ line, listing, title, price, type, variation, sku, ean, errors: [] }], listings: [...], errors: n, global: [...] }
      def parse(bytes, pub, ctx)
        table = Catalog::Xlsx.read(bytes)
        header = table.first.to_a.map { |h| norm(h) }
        idx = HEADERS.to_h { |h| [ h, header.index(norm(h)) ] }
        missing = HEADERS.select { |h| idx[h].nil? && !OPTIONAL.include?(h) }
        return { rows: [], listings: [], errors: 1, global: [ "Colunas não encontradas: #{missing.join(', ')}. Use o modelo baixado no Lunna." ] } if missing.any?

        base = CatalogPublication.slots(ctx.product)
        by_sku = ctx.slots.index_by { |s| s[:sku].to_s.strip.downcase }.merge(base.index_by { |s| s[:sku].to_s.strip.downcase })
        by_name = base.index_by { |s| norm(s[:name].to_s.presence || "Produto (sem variações)") }
        account_skus = {}
        max = (pub.data.dig("category", "max_title_length").presence || Checks::TITLE_MAX).to_i.clamp(1, Checks::TITLE_MAX)
        rows = []
        groups = {}
        table.drop(1).first(MAX_ROWS).each_with_index do |cells, i|
          get = ->(h) { idx[h] ? cells[idx[h]].to_s.strip : "" }
          next if HEADERS.all? { |h| get.(h).blank? }

          row = { line: i + 2, listing: get.("Anúncio"), title: get.("Título").squish, price: get.("Preço"), type: get.("Tipo de anúncio"),
                  variation: get.("Variação"), sku: get.("SKU"), account_sku: get.(ACCOUNT_SKU).sub(/\.0+\z/, "").first(60),
                  ean: get.("EAN (não obrigatório)").gsub(/\D/, ""), errors: [] }
          num = Integer(row[:listing].sub(/\.0+\z/, ""), exception: false)
          row[:errors] << "Anúncio sem número" unless num&.positive?
          # o SKU identifica a variação; sem SKU, vale o nome da variação
          slot = row[:sku].present? ? by_sku[row[:sku].downcase] : by_name[norm(row[:variation])]
          slot = ctx.slots.first if slot.nil? && row[:sku].blank? && !ctx.variations?
          if slot.nil?
            row[:errors] << (row[:sku].present? ? "SKU #{row[:sku]} não é de nenhuma variação do produto" : "Variação não encontrada no produto")
          end
          row[:errors] << "EAN inválido (dígito verificador)" if row[:ean].present? && !CatalogProduct.valid_gtin?(row[:ean]) # EAN não é obrigatório
          rows << row
          next unless num&.positive?

          g = (groups[num] ||= { "title" => nil, "price" => nil, "type" => nil, "eans" => {}, "rows" => [] })
          g["rows"] << row
          if row[:title].present?
            row[:errors] << "Título diferente do da linha #{g['title_line']} do mesmo anúncio" if g["title"] && g["title"] != row[:title]
            row[:errors] << "Título com #{row[:title].length} caracteres (máximo #{max})" if row[:title].length > max
            g["title"] ||= row[:title]
            g["title_line"] ||= row[:line]
          end
          if row[:price].present?
            price = CatalogPublication.money(row[:price])
            if price.nil? || !price.positive? then row[:errors] << "Preço inválido"
            else
              row[:errors] << "Preço diferente da outra linha do mesmo anúncio" if g["price"] && (g["price"] - price).abs > 0.001
              g["price"] ||= price
            end
          end
          if row[:type].present?
            type = TYPES.key(TYPES.values.find { |v| norm(v) == norm(row[:type]) })
            row[:errors] << "Tipo de anúncio deve ser Clássico ou Premium" unless type
            g["type"] ||= type
          end
          next unless slot

          if row[:account_sku].present?
            prev = account_skus[slot[:key]]
            row[:errors] << "SKU nesta conta diferente do de outra linha da mesma variação (#{prev})" if prev && prev != row[:account_sku]
            account_skus[slot[:key]] ||= row[:account_sku]
          end
          row[:errors] << "Variação repetida no mesmo anúncio" if g["eans"].key?(slot[:key])
          g["eans"][slot[:key]] = row[:ean] if row[:ean].present?
        end

        listings = groups.sort.map do |num, g|
          first = g["rows"].first
          first[:errors] << "Anúncio #{num} sem título" if g["title"].blank?
          first[:errors] << "Anúncio #{num} sem preço" if g["price"].nil?
          ctx.slots.each { |s| first[:errors] << "Anúncio #{num} sem a variação #{s[:name]}" if ctx.variations? && !g["eans"].key?(s[:key]) && g["rows"].none? { |r| r[:errors].any? } }
          old = pub.listings[num - 1].to_h
          { "key" => old["key"].presence || SecureRandom.hex(4), "title" => g["title"].to_s, "price" => g["price"], "type" => g["type"] || "classico", "eans" => g["eans"] }
        end
        rows.each { |r| r[:errors].uniq! }
        { rows: rows, listings: listings, skus: account_skus, errors: rows.sum { |r| r[:errors].size }, global: [] }
      rescue Catalog::Xlsx::Error => e
        { rows: [], listings: [], errors: 1, global: [ "Não foi possível ler a planilha: #{e.message}. Envie o arquivo .xlsx baixado no Lunna." ] }
      end

      def norm(s) = I18n.transliterate(s.to_s.downcase).gsub(/[^a-z0-9]/, "")
    end
  end
end
