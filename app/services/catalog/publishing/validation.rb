# "Anunciar / Publicar" › "Conferir no Mercado Livre" (30/11/2026): manda cada anúncio ao validador do ML
# (POST /items/validate), que confere tudo sem criar nada, e estima a margem da promoção (tarifa e frete consultados no
# ML, só leitura). As fotos sobem ao ML só na publicação; aqui vão sem fotos e as recusas por falta de foto são
# ignoradas (o Lunna confere as fotos na conferência dele).
module Catalog
  module Publishing
    module Validation
      PICTURE_CODES = /picture|image|requiresPictures/i

      module_function

      def call(pub, client)
        ctx = Context.new(pub.catalog_product)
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
          promo = pub.data.dig("promotion", "active") ? promotion_estimate(pub, ctx, client, listing) : nil
          { key: listing["key"], number: i + 1, ok: errors.empty?, errors: errors.uniq, warnings: warnings.uniq, promotion: promo }
        end
        { model: up ? "user_products" : "variations", listings: listings, ok: listings.all? { |l| l[:ok] } }
      end

      def promotion_estimate(pub, ctx, client, listing)
        final = (listing["price"].to_f * (1 - pub.data.dig("promotion", "percent").to_f / 100.0)).round(2)
        check = Promotion.new(pub, client).margin_check(listing, ctx.slots.first[:key], final)
        { final_price: final, margin_pct: check[:margin_pct], ok: check[:error].nil?, message: check[:error] }
      end
    end
  end
end
