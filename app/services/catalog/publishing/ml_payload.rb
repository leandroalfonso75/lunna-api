# "Anunciar / Publicar" (30/11/2026): monta o corpo do POST /items do Mercado Livre para um anúncio.
#
# Dois modelos do ML, conforme a conta:
#   - User Products (conta com a tag "user_product_seller", o modelo atual): cada variação é um item próprio, com o
#     family_name (o título escrito na tela; o ML monta o título exibido com a variação) e sem o campo title;
#   - modelo anterior: um item só por anúncio, com title e o array variations (uma por variação).
# Clássico = gold_special, Premium = gold_pro. Medidas da embalagem nos atributos SELLER_PACKAGE_* (cm inteiros e
# peso em gramas, com a unidade). A descrição vai depois, em POST /items/:id/description.
module Catalog
  module Publishing
    module MlPayload
      CONDITIONS = { "novo" => [ "new", "2230284" ], "usado" => [ "used", "2230581" ], "recondicionado" => [ "new", "2230582" ] }.freeze
      WARRANTY_NAMES = { "vendedor" => "Garantia do vendedor", "fabrica" => "Garantia de fábrica", "sem" => "Sem garantia" }.freeze
      AUTO_IDS = %w[BRAND MODEL GTIN SELLER_SKU ITEM_CONDITION SELLER_PACKAGE_HEIGHT SELLER_PACKAGE_WIDTH SELLER_PACKAGE_LENGTH SELLER_PACKAGE_WEIGHT].freeze

      module_function

      # Corpos de um anúncio: [{ slot:, body: }] (User Products: um por variação; modelo anterior: um só, slot nil).
      # pictures: ->(slot_key) { [{ id: }] ou [{ source: }] }
      def bodies(pub, ctx, listing, user_products:, pictures:)
        if user_products || !ctx.variations?
          ctx.slots.map { |s| { slot: s[:key], body: item_body(pub, ctx, listing, s, pictures.(s[:key]), family: user_products) } }
        else
          [ { slot: nil, body: legacy_body(pub, ctx, listing, pictures) } ]
        end
      end

      def item_body(pub, ctx, listing, slot, pics, family:)
        body = common(pub, ctx, listing).merge(
          price: listing["price"].to_f.round(2),
          available_quantity: ctx.publish_quantity(slot[:key]),
          pictures: pics,
          attributes: attributes(pub, ctx, slot, listing)
        )
        family ? body.merge(family_name: listing["title"].to_s.squish) : body.merge(title: listing["title"].to_s.squish)
      end

      # modelo anterior: um item com o array de variações (os atributos de cada variação em attribute_combinations)
      def legacy_body(pub, ctx, listing, pictures)
        all_pics = ctx.slots.flat_map { |s| pictures.(s[:key]) }.uniq
        common(pub, ctx, listing).merge(
          title: listing["title"].to_s.squish, price: listing["price"].to_f.round(2), pictures: all_pics,
          attributes: product_attributes(pub, ctx),
          variations: ctx.slots.map do |s|
            { price: listing["price"].to_f.round(2), available_quantity: ctx.publish_quantity(s[:key]),
              attribute_combinations: variation_attributes(pub, ctx, s),
              picture_ids: pictures.(s[:key]).map { |p| p[:id] || p[:source] },
              attributes: [ listing.dig("eans", s[:key]).present? ? { id: "GTIN", value_name: listing.dig("eans", s[:key]).to_s } : nil,
                            { id: "SELLER_SKU", value_name: s[:sku].to_s } ].compact + per_variation(pub, s) }
          end
        )
      end

      def common(pub, ctx, listing)
        d = pub.data
        cond = CONDITIONS.fetch(ctx.product.condition.to_s, CONDITIONS["novo"])
        shipping = d["shipping"].to_h
        {
          category_id: d.dig("category", "id"), currency_id: "BRL", buying_mode: "buy_it_now",
          listing_type_id: CatalogPublication::LISTING_TYPES.fetch(listing["type"].to_s, "gold_special"),
          condition: cond[0], channels: [ "marketplace" ],
          sale_terms: sale_terms(d, ctx.product),
          shipping: { mode: "me2", free_shipping: shipping["free"] == true, local_pick_up: shipping["pickup"] == true }
        }
      end

      def sale_terms(d, product)
        w = d["warranty"].to_h
        terms = [ { id: "WARRANTY_TYPE", value_name: WARRANTY_NAMES.fetch(w["type"].to_s, "Garantia do vendedor") } ]
        terms << { id: "WARRANTY_TIME", value_name: "#{w['time'].to_i} #{w['unit'].presence || 'meses'}" } if w["type"] != "sem" && w["time"].to_i.positive?
        terms << { id: "MANUFACTURING_TIME", value_name: "#{product.preparation_days} dias" } if product.preparation_days.to_i.positive?
        terms
      end

      def attributes(pub, ctx, slot, listing)
        list = product_attributes(pub, ctx)
        if listing.dig("eans", slot[:key]).present?
          list << { id: "GTIN", value_name: listing.dig("eans", slot[:key]).to_s }
        elsif (reason = empty_gtin_reason(pub))
          list << reason # EAN não é obrigatório: sem ele, o motivo que o ML pede quando a categoria aceita
        end
        list << { id: "SELLER_SKU", value_name: slot[:sku].to_s } if slot[:sku].present?
        list += variation_attributes(pub, ctx, slot)
        taken = list.map { |a| a[:id] }
        list = list + per_variation(pub, slot).reject { |a| taken.include?(a[:id]) }
        own_variation_values(list, ctx, slot)
      end

      # 16/12/2026: um atributo comum com o valor de UMA variação (ex.: FOUNDATION_TONE = "BR39 - Rosado Quente", copiado
      # de um anúncio de uma variação só) ia igual para todas — e o ML pôs "Br39 - Rosado Quente" no título de todas.
      # Valor que é o de uma variação do produto vira o desta variação.
      def own_variation_values(list, ctx, slot)
        return list if slot[:key] == CatalogPublication::SIMPLE_SLOT || ctx.slots.size < 2

        norm = ->(v) { I18n.transliterate(v.to_s.downcase).gsub(/[^a-z0-9]/, "") }
        names = ctx.slots.to_h { |s| [ norm.(s[:name]), s ] }.reject { |k, _| k.blank? }
        mine = slot[:name].to_s
        list.map do |a|
          other = names[norm.(a[:value_name])]
          next a unless other && other[:key] != slot[:key] && a[:id] != "SELLER_SKU"

          a.except(:value_id).merge(value_name: mine)
        end
      end

      # atributos iguais em todas as variações: marca, modelo, condição, embalagem, ficha técnica e os do usuário
      def product_attributes(pub, ctx)
        p = ctx.product
        d = pub.data
        list = []
        list << { id: "BRAND", value_name: p.brand.to_s } if p.brand.present?
        list << { id: "MODEL", value_name: p.model.to_s } if p.model.present?
        list << { id: "ITEM_CONDITION", value_id: CONDITIONS.fetch(p.condition.to_s, CONDITIONS["novo"])[1] }
        package(d).each { |id, v| list << { id: id, value_name: v } }
        regulatory(d).each { |id, v| list << { id: id, value_name: v } }
        taken = list.map { |a| a[:id] }
        d["ml_attributes"].to_h.each do |id, v|
          next if taken.include?(id) || (v["value_id"].blank? && v["value_name"].blank?)

          list << { id: id, value_id: v["value_id"], value_name: v["value_name"] }.compact
          taken << id
        end
        sheet_attributes(d).each do |id, value|
          next if taken.include?(id)

          list << { id: id, value_name: value }
          taken << id
        end
        list
      end

      # medidas finais (com caixa/proteção extra) ou as da embalagem; peso em gramas
      def package(d)
        p = d["package"].to_h
        src = p["extra"] ? p["final"].to_h : p
        return {} unless %w[width height length].all? { |k| src[k].to_i.positive? } && src["weight"].to_f.positive?

        # o validador do ML (30/11/2026) pede número inteiro com a unidade: "12 cm", "800 g"
        { "SELLER_PACKAGE_HEIGHT" => "#{src['height'].to_i} cm", "SELLER_PACKAGE_WIDTH" => "#{src['width'].to_i} cm",
          "SELLER_PACKAGE_LENGTH" => "#{src['length'].to_i} cm", "SELLER_PACKAGE_WEIGHT" => "#{(src['weight'].to_f * 1000).round} g" }
      end

      def regulatory(d)
        r = d["regulatory"].to_h
        ids = Array(d.dig("category", "attributes")).map { |a| a["id"].to_s }
        out = {}
        anvisa = ids.find { |i| i.include?("ANVISA") }
        conama = ids.find { |i| i.include?("CONAMA") }
        out[anvisa] = r["anvisa"].to_s if anvisa && r["anvisa"].present? && !r["anvisa_na"]
        out[conama] = r["conama"].to_s if conama && r["conama"].present? && !r["conama_na"]
        out
      end

      # ficha técnica do produto ligada aos campos da categoria pelo nome ("Cor" → COLOR quando o ML chama de "Cor")
      def sheet_attributes(d)
        attrs = Array(d.dig("category", "attributes"))
        return {} if attrs.empty?

        by_name = attrs.to_h { |a| [ norm(a["name"]), a["id"] ] }
        Array(d["technical_sheet"]).each_with_object({}) do |row, h|
          id = by_name[norm(row["name"])]
          h[id] ||= row["value"].to_s if id && !AUTO_IDS.include?(id)
        end
      end

      # campos de variação preenchidos pela IA ou pelo usuário (cor principal, tom...), por variação
      def per_variation(pub, slot)
        pub.data.dig("ml_variation_attributes", slot[:key]).to_h.map { |id, v| { id: id, value_id: v["value_id"], value_name: v["value_name"] }.compact }
      end

      # categoria com o campo "motivo de não ter EAN": o valor de "o produto não tem código cadastrado" (ou o primeiro)
      def empty_gtin_reason(pub)
        attr = Array(pub.data.dig("category", "attributes")).find { |a| a["id"] == "EMPTY_GTIN_REASON" }
        return nil unless attr

        values = Array(attr["values"])
        v = values.find { |x| x["name"].to_s.match?(/n[ãa]o (tem|possui).*c[óo]digo/i) } || values.first
        v ? { id: "EMPTY_GTIN_REASON", value_id: v["id"] } : nil
      end

      def variation_attributes(pub, ctx, slot)
        return [] if slot[:key] == CatalogPublication::SIMPLE_SLOT

        Array(ctx.product.variation_axes).filter_map do |axis|
          value = slot[:attrs].to_h[axis].to_s
          next if value.blank?

          id = pub.data.dig("variation_attributes", axis)
          id.present? ? { id: id, value_name: value } : { name: axis, value_name: value }
        end
      end

      # ids que já saem preenchidos (para a conferência dos obrigatórios da categoria)
      def filled_attribute_ids(pub, ctx)
        listing = pub.listings.first || {}
        slot = ctx.slots.first
        ids = attributes(pub, ctx, slot, listing).filter_map { |a| a[:id] }
        ids += %w[GTIN SELLER_SKU] # conferidos por variação
        ids += pub.data["variation_attributes"].to_h.values
        ids += pub.data["ml_variation_attributes"].to_h.values.flat_map(&:keys)
        ids.uniq
      end

      def norm(s) = I18n.transliterate(s.to_s.downcase).gsub(/[^a-z0-9]/, "")
    end
  end
end
