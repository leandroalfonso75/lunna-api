# "Anunciar / Publicar" › "Conferir no Mercado Livre" (30/11/2026): manda cada anúncio ao validador do ML
# (POST /items/validate), que confere tudo sem criar nada, e estima a margem pelo preço cheio contra os limites da promoção
# (tarifa e frete consultados no ML, só leitura). As fotos sobem ao ML só na publicação; aqui vão sem fotos e as recusas por falta de foto são
# ignoradas (o Lunna confere as fotos na conferência dele).
module Catalog
  module Publishing
    module Validation
      PICTURE_CODES = /picture|image|requiresPictures/i

      module_function

      def call(pub, client)
        ctx = Context.new(pub.catalog_product, pub)
        up = Array((client.user(pub.ml_account.seller_id)["tags"] rescue [ "user_product_seller" ])).include?("user_product_seller")
        listings = pub.listings.each_with_index.map do |listing, i|
          errors = []
          warnings = []
          MlPayload.bodies(pub, ctx, listing, user_products: up, pictures: ->(_k) { [] }).each do |entry|
            res = client.validate_item(entry[:body])
            next if res[:ok]

            causes = res[:causes].reject { |c| c["code"].to_s.match?(PICTURE_CODES) || c["message"].to_s.match?(PICTURE_CODES) }
            t = MlErrors.translate_causes(causes)
            t = { errors: [ MlErrors.translate_one(res[:error].to_s, res[:message].to_s) ], warnings: [] } if causes.empty? && res[:causes].empty?
            slot = ctx.slots.find { |s| s[:key] == entry[:slot] }
            prefix = slot && slot[:name].present? ? "#{slot[:name]}: " : ""
            errors.concat(t[:errors].map { |e| prefix + e })
            warnings.concat(t[:warnings].map { |w| prefix + w })
          end
          { key: listing["key"], number: i + 1, ok: errors.empty?, errors: errors.uniq, warnings: warnings.uniq, margin: margin_estimate(pub, ctx, client, listing) }
        end
        { model: up ? "user_products" : "variations", listings: listings, ok: listings.all? { |l| l[:ok] } }
      end

      # Margem do anúncio pelo preço cheio, na mesma conta das promoções do Lunna (preço − custo − tarifa e frete do ML −
      # impostos − despesas fixas), comparada com os limites da promoção (os da tela ou os padrões da empresa).
      def margin_estimate(pub, ctx, client, listing)
        price = listing["price"].to_f
        return nil unless price.positive?

        company = pub.ml_account&.settings_company || pub.company # impostos e margens da conta (15/12/2026)
        pr = pub.data["promotion"].to_h
        cost = ctx.cost_for(ctx.slots.first[:key])
        type = CatalogPublication::LISTING_TYPES.fetch(listing["type"].to_s, "gold_special")
        if pr["mode"] == "price"
          min = pr["min_price"]
          msg = min && min.to_f > price ? format("O valor mínimo (R$ %.2f) é maior que o preço do anúncio: nenhuma promoção caberá.", min.to_f).tr(".", ",") : nil
          return { price: price, mode: "price", min_price: min, max_price: pr["max_price"], ok: msg.nil?, message: msg }
        end
        return { price: price, mode: "margin", margin_pct: nil, ok: false, message: "Sem custo do produto no Lunna: a margem não pode ser calculada." } unless cost.to_f.positive?

        fee = client.listing_prices(price: price, listing_type_id: type, category_id: pub.data.dig("category", "id"))
        fee = fee.first if fee.is_a?(Array)
        ship = pub.data.dig("shipping", "free") ? shipping_cost(pub, client, price, type) : 0.0
        profit = price - cost.to_f - fee.to_h["sale_fee_amount"].to_f - ship - price * (company.tax_pct.to_f + company.fixed_expenses_pct.to_f) / 100.0
        margin = (profit / price * 100).round(2)
        min = (pr["min_margin_pct"] || company.min_margin_pct)&.to_f
        max = (pr["max_margin_pct"] || company.max_margin_pct)&.to_f
        msg = min && margin < min ? format("Margem de %.1f%% no preço cheio, abaixo da mínima de %.1f%%: a rotina de promoções não vai dar desconto.", margin, min) : nil
        { price: price, mode: "margin", margin_pct: margin, min_margin_pct: min, max_margin_pct: max, ok: msg.nil?, message: msg }
      rescue Ml::Client::Error => e
        { price: price, ok: false, message: "Não foi possível consultar a tarifa do Mercado Livre: #{MlErrors.from_error(e)}" }
      end

      def shipping_cost(pub, client, price, type)
        p = pub.data["package"].to_h
        src = p["extra"] ? p["final"].to_h : p
        dims = "#{src['height'].to_i}x#{src['width'].to_i}x#{src['length'].to_i},#{(src['weight'].to_f * 1000).round}"
        client.shipping_free_estimate(pub.ml_account.seller_id, dimensions: dims, item_price: price, listing_type_id: type).dig("coverage", "all_country", "list_cost").to_f
      rescue Ml::Client::Error
        0.0
      end
    end
  end
end
