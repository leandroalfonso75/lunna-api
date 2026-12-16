# "Replicar para outra conta" (14/12/2026, pedido do dono): a partir de um anúncio da conta A, monta no Lunna o rascunho
# do Anunciar para a conta B, sem publicar nada:
# - o produto: o do Lunna com o mesmo SKU (ERP ou criado no Lunna); sem cadastro, cria um produto do Lunna com os dados
#   do anúncio;
# - as fotos do anúncio são baixadas (na ordem) e guardadas no cadastro do produto (se ele ainda não tem fotos daquele
#   anúncio), e o rascunho usa exatamente elas — ao publicar, o Lunna as envia de novo para a conta B;
# - fotos por variação (15/12/2026, pedido do dono): produto com variações, cada foto vai para a variação dela (pelo SKU da
#   variação no ML, ou o SKU do anúncio quando ele é de uma variação só), na mesma ordem; o rascunho usa só elas nessa
#   variação — nunca viram fotos gerais que apareceriam em todas as variações;
# - título, preço, tipo de anúncio, categoria (com a ficha do ML), atributos, descrição, garantia e medidas vêm do anúncio;
# - catálogo: se o anúncio de origem é de um produto de catálogo, o id fica no rascunho para a conta B tentar o vínculo;
# - registro: data["replicated_from"] = { item_id, account_id, nickname, at }.
# O que é da conta B (SKU, EAN, estoque, preço, tipo, frete) o usuário confere no Anunciar ("Dados desta conta").
module Catalog
  module Publishing
    class Replicate
      class Error < StandardError; end

      Result = Struct.new(:product, :publication, :photos_imported, :warnings, keyword_init: true)

      MAX_PHOTOS = 12
      LISTING_TYPES = { "gold_pro" => "premium", "gold_special" => "classico" }.freeze
      SKIP_ATTRS = %w[SELLER_SKU GTIN ITEM_CONDITION].freeze # o que é de cada conta (ou já vem de outro campo)

      def self.call(company, item_id:, source:, target:, user:, client: nil, http: nil)
        new(company, item_id, source, target, user, client, http).call
      end

      def initialize(company, item_id, source, target, user, client, http)
        @company = company
        @item_id = item_id.to_s.strip.upcase
        @source = source
        @target = target
        @user = user
        @client = client
        @http = http
        @warnings = []
      end

      def call
        raise Error, "Escolha outra conta: a de destino é a mesma do anúncio." if @source.id == @target.id
        raise Error, "A conta de destino não é desta empresa." unless @target.company_id == @company.id

        item = client.item_with_variation_attrs(@item_id)
        raise Error, "Anúncio #{@item_id} não encontrado na conta #{@source.nickname}." if item.blank? || item["id"].blank?

        product = product_for(item)
        photos = product.variations.any? ? import_variation_photos(product, item) : { CatalogPublication::SIMPLE_SLOT => import_photos(product, item) }
        pub = draft(product, item, photos)
        Result.new(product: product, publication: pub, photos_imported: photos.values.flatten.uniq.size, warnings: @warnings)
      end

      private

      def client
        @client ||= begin
          Ml::OAuth.refresh!(@source)
          Ml::Client.new(access_token: @source.reload.access_token)
        end
      end

      def sku_of(item)
        attr = Array(item["attributes"]).find { |a| a["id"] == "SELLER_SKU" }
        (attr && attr["value_name"]).presence || item["seller_custom_field"].presence ||
          MlItem.where(ml_account_id: @source.id, item_id: @item_id).pick(:sku)
      end

      # o produto do Lunna com o SKU do anúncio (do ERP ou criado no Lunna); sem cadastro, um produto do Lunna novo
      def product_for(item)
        sku = sku_of(item)
        found = sku.present? && (@company.catalog_products.where(sku: sku).order(Arel.sql("source = 'erp' DESC"), :id).first ||
                                 @company.catalog_products.find { |p| p.variations.any? { |v| v["sku"] == sku } })
        return found if found

        @warnings << "O anúncio não tem SKU: o produto foi criado no Lunna sem SKU; informe-o no Anunciar." if sku.blank?
        product = @company.catalog_products.new(
          kind: "simple", source: "lunna", status: "pronto", name: item["title"].to_s.first(200), sku: sku.presence,
          price: item["price"], gtin: attr_value(item, "GTIN"), brand: attr_value(item, "BRAND"), model: attr_value(item, "MODEL"),
          description: description_of(item), titles: [ item["title"].to_s.first(60) ],
          technical_sheet: Array(item["attributes"]).filter_map { |a| { "name" => a["name"], "value" => a["value_name"] } if a["value_name"].present? && !SKIP_ATTRS.include?(a["id"]) }
        )
        if !product.valid? && product.errors.key?(:gtin)
          @warnings << "O EAN do anúncio de origem não é válido; o produto ficou sem EAN (informe no Anunciar)."
          product.gtin = nil
        end
        product.save!
        product
      end

      def attr_value(item, id) = Array(item["attributes"]).find { |a| a["id"] == id }&.dig("value_name").presence

      def description_of(item)
        @description ||= client.item_description(item["id"]).to_h["plain_text"].to_s.strip
      rescue Ml::Client::Error
        ""
      end

      # baixa as fotos do anúncio, na ordem, e guarda no cadastro do produto (as que já vieram deste anúncio não repetem)
      def import_photos(product, item)
        pics = Array(item["pictures"]).first(MAX_PHOTOS)
        existing = product.assets.where(kind: "foto", origin: "anuncio").index_by(&:name)
        pics.each_with_index.filter_map do |pic, i|
          name = "anuncio #{@item_id} foto #{pic['id']}"
          next existing[name].id if existing[name]

          bytes, mime = download(pic["secure_url"].presence || pic["url"])
          next unless bytes

          product.assets.create!(kind: "foto", origin: "anuncio", review_status: "aprovada", mime: mime, data: bytes, name: name,
                                 position: product.assets.where(kind: "foto").count + i + 1).id
        end
      end

      # produto com variações: { chave da variação => [ids das fotos, na ordem do anúncio] }
      def import_variation_photos(product, item)
        by_sku = product.variations.each_with_object({}) { |v, h| h[v["sku"].to_s.strip.downcase] = v["key"] if v["sku"].present? }
        urls = Array(item["pictures"]).to_h { |p| [ p["id"], p["secure_url"].presence || p["url"] ] }
        plan = {}
        vars = Array(item["variations"])
        if vars.any?
          vars.each do |v|
            key = by_sku[variation_sku(v).to_s.strip.downcase]
            next @warnings << "Uma variação do anúncio (#{variation_label(v)}) não tem SKU igual a uma variação do produto; as fotos dela ficaram de fora." unless key

            plan[key] = Array(v["picture_ids"]).presence || urls.keys
          end
        else
          key = by_sku[sku_of(item).to_s.strip.downcase]
          if key then plan[key] = urls.keys
          else @warnings << "O SKU do anúncio não é de nenhuma variação do produto; as fotos não foram copiadas (escolha no Anunciar)."
          end
        end

        existing = product.assets.where(kind: "foto", origin: "anuncio").index_by { |a| [ a.name, a.variation_key ] }
        bytes_of = {}
        plan.to_h do |key, pic_ids|
          ids = pic_ids.first(MAX_PHOTOS).each_with_index.filter_map do |pic_id, i|
            name = "anuncio #{@item_id} foto #{pic_id}"
            next existing[[ name, key ]].id if existing[[ name, key ]]

            bytes, mime = (bytes_of[pic_id] ||= download(urls[pic_id]))
            next unless bytes

            product.assets.create!(kind: "foto", origin: "anuncio", review_status: "aprovada", mime: mime, data: bytes, name: name,
                                   variation_key: key, position: i + 1).id
          end
          [ key, ids ]
        end
      end

      def variation_sku(v)
        attr = Array(v["attributes"]).find { |a| a["id"] == "SELLER_SKU" }
        (attr && attr["value_name"]).presence || v["seller_custom_field"].presence
      end

      def variation_label(v) = Array(v["attribute_combinations"]).map { |a| a["value_name"] }.compact.join(" / ").presence || v["id"].to_s

      def download(url)
        return [ nil, nil ] if url.blank?

        uri = URI(url)
        res = (@http || Net::HTTP).start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 5, read_timeout: 15) { |h| h.get(uri.request_uri) }
        unless res.is_a?(Net::HTTPSuccess)
          @warnings << "Uma foto do anúncio não pôde ser baixada (#{res.code})."
          return [ nil, nil ]
        end
        mime = res["content-type"].to_s.split(";").first
        mime = "image/jpeg" unless %w[image/png image/jpeg image/webp].include?(mime)
        [ res.body, mime ]
      rescue StandardError => e
        @warnings << "Uma foto do anúncio não pôde ser baixada (#{e.class.name.demodulize})."
        [ nil, nil ]
      end

      def draft(product, item, photos)
        ctx = Context.new(product)
        data = Prefill.call(product, ctx)
        data["account_id"] = @target.id
        listing = data["listings"].first
        listing["title"] = title_without_variation(item["title"].to_s.squish, product).first(120)
        listing["price"] = item["price"]&.to_f&.round(2)
        listing["type"] = LISTING_TYPES.fetch(item["listing_type_id"].to_s, "classico")
        data["description"] = description_of(item).presence || data["description"]
        own_names = product.variations.size > 1 ? CatalogPublication.slots(product).map { |s| s[:name].to_s.downcase.squish } : []
        data["ml_attributes"] = Array(item["attributes"]).each_with_object({}) do |a, h|
          next if SKIP_ATTRS.include?(a["id"]) || (a["value_id"].blank? && a["value_name"].blank?)
          next if own_names.include?(a["value_name"].to_s.downcase.squish) # valor de uma variação só (ex.: o tom BR39): vai o de cada variação

          h[a["id"]] = { "value_id" => a["value_id"], "value_name" => a["value_name"], "source" => "usuario", "origin" => "anúncio #{@item_id}" }
        end
        data["warranty"] = warranty_of(item) || data["warranty"]
        data["shipping"] = data["shipping"].merge("free" => item.dig("shipping", "free_shipping") == true) if item["shipping"].is_a?(Hash)
        # cada variação com as fotos do anúncio de origem, só elas (as outras fotos do produto ficam de fora nela)
        ctx = Context.new(product.reload)
        data["photos"] = photos.select { |_, ids| ids.any? }.to_h do |key, ids|
          [ key, { "order" => ids, "off" => ctx.candidates_for(key).map(&:id) - ids } ]
        end
        data["catalog_product_id"] = item["catalog_product_id"] if item["catalog_product_id"].present?
        data["replicated_from"] = { "item_id" => @item_id, "account_id" => @source.id, "nickname" => @source.nickname, "at" => Time.current.iso8601 }
        data["quantity_set"] = true # um anúncio, como o de origem
        pub = product.publications.create!(company: @company, channel: "mercado_livre", data: data, ml_account_id: @target.id, created_by: @user)
        apply_category(pub, item["category_id"])
        pub
      end

      # a categoria do anúncio de origem, com a ficha do ML (lida pela conta B, que é quem vai publicar)
      def apply_category(pub, category_id)
        return if category_id.blank?

        target_client = MlClientFor.call(pub) or return
        cat = Category.load(target_client, category_id)
        pub.update!(data: pub.data.merge("category" => cat)) if cat["listing_allowed"]
      rescue StandardError => e
        @warnings << "A categoria do anúncio não pôde ser carregada (#{e.class.name.demodulize}); escolha no Anunciar."
      end

      # anúncio de uma variação só (ex.: "... Br39 - Rosado Quente") virando anúncio com todas: tira a variação do título
      def title_without_variation(title, product)
        return title if product.variations.size < 2

        product.variations.each do |v|
          name = Array(v["attrs"].to_h.values).join(" / ")
          [ name, name.split(/\s+-\s+/).first ].compact_blank.uniq.each do |part|
            next if part.length < 3

            stripped = title.gsub(/(?<![[:alnum:]])#{Regexp.escape(part)}(?![[:alnum:]])/i, " ").squish.sub(/[\s\-–]+\z/, "")
            return stripped if stripped != title && stripped.length >= 10
          end
        end
        title
      end

      def warranty_of(item)
        terms = Array(item["sale_terms"])
        type = terms.find { |t| t["id"] == "WARRANTY_TYPE" }&.dig("value_name").to_s
        time = terms.find { |t| t["id"] == "WARRANTY_TIME" }&.dig("value_name").to_s
        return nil if type.blank? && time.blank?

        Prefill.parse_warranty([ type, time ].join(" "))
      end
    end
  end
end
