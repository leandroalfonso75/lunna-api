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
      class PartialError < StandardError; end

      # falha momentânea do ML (5xx ou muitas chamadas): tenta de novo no fim, só as que faltaram, com estas esperas em
      # segundos (19/12/2026). Sem resposta e 504 ficam de fora: o anúncio pode ter sido criado e ainda não aparecer.
      RETRY_WAITS = [ 30, 60 ].freeze

      PICTURES_KEY = "_pictures"
      MODEL_KEY = "_model"

      def self.call(pub, client:, tools: Catalog::Images::Tools) = new(pub, client, tools: tools).call

      def initialize(pub, client, tools: Catalog::Images::Tools)
        @tools = tools
        @pub = pub
        @client = client
        @ctx = Context.new(pub.catalog_product, pub)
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
            r.delete("note")
            publish_listing(listing, r, results)
            r.merge!("status" => "publicado", "finished_at" => Time.current.iso8601)
          rescue PartialError => e
            r.merge!("status" => "erro", "error" => e.message)
          rescue Ml::Client::Error => e
            r.merge!("status" => "erro", "error" => MlErrors.from_error(e))
          rescue StandardError => e
            Rails.logger.error("[publicar] #{e.class}: #{e.message}")
            r.merge!("status" => "erro", "error" => "Falha inesperada ao publicar: #{e.message.first(160)}")
          end
          if @pub.data.dig("shipping", "flex") && @flex_account == false
            r["note"] = "Publicado sem o Mercado Envios Flex: a conta #{@account.nickname} não tem o Flex ativo no Mercado Livre."
          end
          save(results)
        end

        zero_placeholders(results)
        apply_promotion_rules(results)
        states = @pub.listings.map { |l| results.dig(l["key"], "status") }
        status = if states.all?("publicado") then "publicado" elsif states.include?("publicado") then "parcial" else "erro" end
        @pub.update!(status: status, results: results, published_at: (status == "erro" ? @pub.published_at : Time.current))
        sync_new_items(results)
        @pub
      end

      # Os anúncios novos entram já na lista de Anúncios do Lunna (sem esperar a sincronização de 5 minutos): a tela leva
      # para lá depois de publicar (11/12/2026). Só leitura no ML; falha aqui não muda o resultado da publicação.
      def sync_new_items(results)
        ids = @pub.listings.flat_map { |l| results.dig(l["key"], "items").to_h.values.filter_map { |it| it["id"] } }.uniq
        Ml::Sync::Items.call(@client, @account, ids) if ids.any? && @account
      rescue StandardError => e
        Rails.logger.warn("[publicar] anúncios novos não sincronizados agora: #{e.class}: #{e.message}")
      end

      private

      def publish_listing(listing, r, results)
        up = results[MODEL_KEY] == "user_products"
        pictures = ->(slot_key) { @ctx.photos_for(slot_key).map { |a| { id: picture_id(a, results) } } }
        entries = MlPayload.bodies(@pub, @ctx, listing, user_products: up, pictures: pictures)
        failed = publish_entries(entries, listing, r, results)
        RETRY_WAITS.each do |wait|
          again = failed.select { |f| f[:retry] }
          break if again.empty?

          pause(wait)
          failed = failed.reject { |f| f[:retry] } + publish_entries(again.map { |f| f[:entry] }, listing, r, results)
        end
        return if failed.empty?

        total = r["items"].size
        # nada subiu: o erro do ML como sempre; parte subiu: quais faltaram
        raise PartialError, failed.first[:error] if r["items"].values.none? { |it| it["id"].present? }

        raise PartialError, partial_message(failed, total)
      end

      def pause(seconds) = sleep(seconds)

      # => as que não subiram: [{ entry:, name:, error:, transient:, retry: }]
      def publish_entries(entries, listing, r, results)
        entries.filter_map do |entry|
          item = (r["items"][entry[:slot] || "anuncio"] ||= {})
          next if item["id"].present?

          # 16/12/2026: uma variação recusada não para as outras; o erro fica nela e o "Publicar" de novo cria só as que faltam
          begin
            publish_entry(entry, listing, item, results)
            item.delete("error")
            nil
          rescue Ml::Client::Error => e
            status = e.status.to_i
            item["error"] = MlErrors.from_error(e)
            item.delete("creating_at") if item["id"].blank? && status.between?(400, 499) # recusado: nada foi criado
            save(results)
            Rails.logger.warn("[publicar] #{@pub.id} #{entry[:slot] || 'anuncio'}: #{e.message.first(300)}")
            { entry: entry, name: @ctx.slots.find { |s| s[:key] == entry[:slot] }&.dig(:name) || "anúncio", error: item["error"],
              transient: MlErrors.transient?(e), retry: MlErrors.transient?(e) && ![ 0, 504 ].include?(status) }
          end
        end
      end

      # todas as que faltaram, juntas pelo motivo; falha momentânea do ML não é algo para o usuário corrigir
      def partial_message(failed, total)
        head = "#{failed.size} de #{total} variações #{failed.size == 1 ? 'não subiu' : 'não subiram'}."
        soft, hard = failed.partition { |f| f[:transient] }
        parts = []
        parts << "Falha momentânea do Mercado Livre em: #{soft.map { |f| f[:name] }.join(', ')}. Não há nada para corrigir nelas." if soft.any?
        hard.group_by { |f| f[:error] }.each { |error, list| parts << "#{list.map { |f| f[:name] }.join(', ')}: #{error}" }
        "#{head} #{parts.join(' ')} As outras já estão no Mercado Livre. #{hard.any? ? 'Corrija e clique' : 'Clique'} em Publicar de novo: só as que faltam são criadas."
      end

      def publish_entry(entry, listing, item, results)
        begin
          if item["creating_at"].present? && (found = recover(entry, listing, item["creating_at"], results))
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

      # "1 unidade e zerar depois" (15/12/2026): as variações que foram com 1 unidade só para poder publicar voltam a 0 no
      # ML logo depois de criadas (só elas; o estoque do Lunna/ERP não muda). Até 3 tentativas; falhando, o resultado avisa.
      ZERO_TRIES = 3
      def zero_placeholders(results)
        return unless @ctx.one_then_zero?

        @pub.listings.each do |listing|
          r = results[listing["key"]].to_h
          items = r["items"].to_h
          items.each do |slot_key, item|
            next if item["id"].blank? || item["zeroed"] == "ok"

            slots = slot_key == "anuncio" ? @ctx.slots.select { |s| @ctx.placeholder_stock?(s[:key]) } : [ @ctx.slots.find { |s| s[:key] == slot_key } ].compact.select { |s| @ctx.placeholder_stock?(s[:key]) }
            next if slots.empty?

            body = slot_key == "anuncio" ? legacy_zero_body(item["id"], slots) : { available_quantity: 0 }
            next if body.nil?

            tries = 0
            begin
              tries += 1
              @client.update_item(item["id"], body)
              item["zeroed"] = "ok"
              item["zeroed_at"] = Time.current.iso8601
            rescue Ml::Client::Error => e
              retry if tries < ZERO_TRIES && (sleep(2 * tries) || true)
              item["zeroed"] = "erro"
              item["warning"] = [ item["warning"], "ATENÇÃO: não foi possível zerar o estoque de 1 unidade (#{slots.map { |s| s[:name] }.join(', ')}): #{MlErrors.from_error(e)}. Zere no Mercado Livre." ].compact.join(" ")
            end
          end
        end
        save(results)
      end

      # modelo antigo (um item com variações): zera só as variações que foram com 1 unidade, pelos ids do ML
      def legacy_zero_body(item_id, slots)
        full = @client.item_full(item_id)
        skus = slots.map { |s| s[:sku].to_s.downcase }
        vars = Array(full["variations"]).select do |v|
          sku = Array(v["attributes"]).find { |a| a["id"] == "SELLER_SKU" }&.dig("value_name") || v["seller_custom_field"]
          skus.include?(sku.to_s.downcase)
        end
        return nil if vars.empty?

        { variations: vars.map { |v| { id: v["id"], available_quantity: 0 } } }
      end

      # Promoção: as mesmas regras da seção Promoções, gravadas em cada anúncio criado (MlPromotionSetting): margem
      # mínima/máxima ou valor mínimo/máximo (vazio = padrão da empresa) e "Não automatizar". A rotina de promoções (com a
      # recuperação e a conferência de hora em hora) cuida do resto quando a sincronização trouxer o anúncio.
      def apply_promotion_rules(results)
        pr = @pub.data["promotion"].to_h
        mode = pr["mode"] == "price" ? "price" : "margin"
        @pub.listings.each do |listing|
          results.dig(listing["key"], "items").to_h.each do |slot_key, item|
            next if item["id"].blank?

            sku = slot_key == "anuncio" ? @ctx.slots.first[:sku] : @ctx.slots.find { |s| s[:key] == slot_key }&.dig(:sku)
            setting = @account.ml_promotion_settings.find_or_initialize_by(item_id: item["id"])
            setting.assign_attributes(sku: sku, limit_mode: mode, automation_enabled: !pr["no_automation"], updated_by: @pub.published_by,
                                      min_margin_pct: mode == "margin" ? pr["min_margin_pct"] : nil, max_margin_pct: mode == "margin" ? pr["max_margin_pct"] : nil,
                                      min_price: mode == "price" ? pr["min_price"] : nil, max_price: mode == "price" ? pr["max_price"] : nil)
            item["promotion_rules"] = setting.save ? "ok" : setting.errors.full_messages.join(", ")
          end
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
        if @pub.data.dig("shipping", "flex") && item["flex"].nil? && flex_account?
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

      # conta sem o Envios Flex (ex.: anúncio replicado de uma conta que tem): nem pede, e o resultado avisa uma vez só
      def flex_account?
        return @flex_account unless @flex_account.nil?

        @flex_account = begin
          Array(@client.flex_subscriptions(@account.seller_id)).any? { |s| s["mode"].to_s.upcase == "FLEX" && s["status"] == "in" }
        rescue Ml::Client::NotFound
          false
        rescue Ml::Client::Error
          true # sem resposta: tenta, e o ML diz
        end
      end

      # anúncios já ligados a algum rascunho desta conta: nunca são "o que faltou gravar". Dois anúncios do mesmo produto
      # têm os mesmos SKUs (19/12/2026: a variação que faltava em um adotaria a do outro, e não seria criada).
      def known_ids(results)
        others = CatalogPublication.where(ml_account_id: @account.id).where.not(id: @pub.id).pluck(:results)
        [ results, *others ].flat_map { |res| res.to_h.values.grep(Hash).flat_map { |r| r["items"].to_h.values.grep(Hash).filter_map { |i| i["id"] } } }.to_set
      end

      def same_title?(body, listing)
        names = [ body["family_name"], body["title"] ].compact_blank.map { |n| n.to_s.squish.downcase }
        names.empty? || names.include?(listing["title"].to_s.squish.downcase)
      end

      # tentativa anterior caiu entre criar e gravar: o anúncio desse SKU criado a partir daquele momento
      def recover(entry, listing, creating_at, results)
        sku = entry[:slot] ? @ctx.slots.find { |s| s[:key] == entry[:slot] }&.dig(:sku) : @ctx.slots.first[:sku]
        return nil if sku.blank?

        known = known_ids(results)
        ids = Array(@client.items_by_seller_sku(@account.seller_id, sku)).reject { |id| known.include?(id) }
        return nil if ids.empty?

        since = Time.zone.parse(creating_at) - 2.minutes
        type = CatalogPublication::LISTING_TYPES[listing["type"].to_s]
        Array(@client.items_multiget(ids)).filter_map { |row| row["body"] }.find do |b|
          Time.zone.parse(b["date_created"].to_s) >= since && b["listing_type_id"] == type && same_title?(b, listing)
        rescue ArgumentError, TypeError
          false
        end&.then { |b| { "id" => b["id"], "permalink" => b["permalink"], "status" => b["status"], "title" => b["title"], "recovered" => true } }
      end

      def picture_id(asset, results)
        cache = (results[PICTURES_KEY] ||= {})
        cache[asset.id.to_s] ||= begin
          # 16/12/2026: o ML recusou fotos de 500 px (ele recorta as margens brancas e a foto fica menor que o mínimo);
          # toda foto sobe em JPEG com o lado maior de 1200 px ou mais
          bytes, mime, ext = begin
            [ @tools.for_ml(asset.data), "image/jpeg", "jpg" ]
          rescue StandardError => e
            Rails.logger.warn("[publicar] foto #{asset.id} sem ajuste (#{e.class}): vai a original")
            [ asset.data, asset.mime, asset.mime.to_s.split("/").last.sub("jpeg", "jpg") ]
          end
          @client.upload_picture(bytes, filename: "foto-#{asset.id}.#{ext}", mime: mime)["id"]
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
