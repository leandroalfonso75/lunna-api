# "Anunciar / Publicar" (30/11/2026): publica os anúncios de um rascunho no Mercado Livre, um de cada vez, gravando o
# resultado de cada um logo que sai (código MLB, link, erro em português). Só roda quando o usuário clica em Publicar
# e confirma.
#
# Sem duplicar: anúncio (ou variação) que já tem código não é criado de novo; se uma tentativa anterior caiu entre o
# envio e a gravação do código, procura no ML pelo SKU um anúncio criado naquele momento e o adota em vez de criar.
# Fotos: sobem uma vez (o id do ML fica guardado e é reaproveitado entre anúncios e tentativas).
module Catalog
  module Publishing
    class Publisher
      PICTURES_KEY = "_pictures"
      MODEL_KEY = "_model"

      def self.call(pub, client:) = new(pub, client).call

      def initialize(pub, client)
        @pub = pub
        @client = client
        @ctx = Context.new(pub.catalog_product)
        @account = pub.ml_account
      end

      def call
        results = @pub.results.deep_dup
        results[MODEL_KEY] ||= user_products? ? "user_products" : "variations"
        save(results)

        @pub.listings.each do |listing|
          r = (results[listing["key"]] ||= {})
          next if r["status"] == "publicado"

          r.merge!("status" => "publicando", "error" => nil, "started_at" => Time.current.iso8601)
          r["items"] ||= {}
          save(results)
          begin
            publish_listing(listing, r, results)
            r.merge!("status" => "publicado", "finished_at" => Time.current.iso8601)
          rescue Ml::Client::Error => e
            r.merge!("status" => "erro", "error" => MlErrors.from_error(e))
          rescue StandardError => e
            Rails.logger.error("[publicar] #{e.class}: #{e.message}")
            r.merge!("status" => "erro", "error" => "Falha inesperada ao publicar: #{e.message.first(160)}")
          end
          save(results)
        end

        states = @pub.listings.map { |l| results.dig(l["key"], "status") }
        status = if states.all?("publicado") then "publicado" elsif states.include?("publicado") then "parcial" else "erro" end
        @pub.update!(status: status, results: results, published_at: (status == "erro" ? @pub.published_at : Time.current))
        @pub
      end

      private

      def publish_listing(listing, r, results)
        up = results[MODEL_KEY] == "user_products"
        pictures = ->(slot_key) { @ctx.photos_for(slot_key).map { |a| { id: picture_id(a, results) } } }
        MlPayload.bodies(@pub, @ctx, listing, user_products: up, pictures: pictures).each do |entry|
          key = entry[:slot] || "anuncio"
          item = (r["items"][key] ||= {})
          next if item["id"].present?

          if item["creating_at"].present? && (found = recover(entry, listing, item["creating_at"]))
            item.merge!(found)
          else
            item["creating_at"] = Time.current.iso8601
            save(results)
            created = @client.create_item(entry[:body])
            item.merge!("id" => created["id"], "permalink" => created["permalink"], "status" => created["status"],
                        "title" => created["title"], "user_product_id" => created["user_product_id"])
          end
          save(results)
          finish_item(item, results)
        end
      end

      # descrição e Flex de um anúncio criado (uma vez cada)
      def finish_item(item, results)
        text = @pub.data["description"].to_s
        unless item["description"] == "ok" || text.blank?
          begin
            @client.create_description(item["id"], text)
            item["description"] = "ok"
          rescue Ml::Client::Error => e
            item["description"] = "erro"
            item["warning"] = "Anúncio criado, mas a descrição não foi aceita: #{MlErrors.from_error(e)}"
          end
        end
        if @pub.data.dig("shipping", "flex") && item["flex"].nil?
          begin
            @client.flex_enable_item(item["id"])
            item["flex"] = "ok"
          rescue Ml::Client::Error => e
            item["flex"] = "erro"
            item["warning"] = [ item["warning"], "Flex não ativado: #{MlErrors.from_error(e)}" ].compact.join(" ")
          end
        end
        save(results)
      end

      # tentativa anterior caiu entre criar e gravar: o anúncio desse SKU criado a partir daquele momento
      def recover(entry, listing, creating_at)
        sku = entry[:slot] ? @ctx.slots.find { |s| s[:key] == entry[:slot] }&.dig(:sku) : @ctx.slots.first[:sku]
        return nil if sku.blank?

        ids = @client.items_by_seller_sku(@account.seller_id, sku)
        return nil if ids.empty?

        since = Time.zone.parse(creating_at) - 2.minutes
        type = CatalogPublication::LISTING_TYPES[listing["type"].to_s]
        Array(@client.items_multiget(ids)).filter_map { |row| row["body"] }.find do |b|
          Time.zone.parse(b["date_created"].to_s) >= since && b["listing_type_id"] == type
        rescue ArgumentError, TypeError
          false
        end&.then { |b| { "id" => b["id"], "permalink" => b["permalink"], "status" => b["status"], "title" => b["title"], "recovered" => true } }
      end

      def picture_id(asset, results)
        cache = (results[PICTURES_KEY] ||= {})
        cache[asset.id.to_s] ||= begin
          ext = asset.mime.to_s.split("/").last.sub("jpeg", "jpg")
          @client.upload_picture(asset.data, filename: "foto-#{asset.id}.#{ext}", mime: asset.mime)["id"]
        end
      end

      def user_products?
        Array(@client.user(@account.seller_id)["tags"]).include?("user_product_seller")
      rescue Ml::Client::Error
        true # o modelo atual do ML; o anterior só vale para contas ainda não migradas
      end

      def save(results) = @pub.update_columns(results: results, updated_at: Time.current)
    end
  end
end
