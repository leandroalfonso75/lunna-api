# "Anunciar / Publicar" (30/11/2026): conferência antes de publicar. O botão Publicar só libera sem pendências.
#   pending: o que impede a publicação (com a seção da tela onde corrigir); warnings: avisos que não impedem.
module Catalog
  module Publishing
    module Checks
      TITLE_MAX = 60
      LINK = %r{https?://|www\.|\b[\w-]+\.(com|net|org|br|io|shop|store)(\.br)?\b}i
      EMAIL = /[\w.+-]+@[\w-]+\.[\w.]+/
      PHONE = /(\(?\b\d{2}\)?\s?)?\b9?\d{4}[-\s]?\d{4}\b/
      EMOJI = /[\p{Extended_Pictographic}\u{1F1E6}-\u{1F1FF}]/

      Result = Struct.new(:pending, :warnings, keyword_init: true) do
        def ok? = pending.empty?
        def as_json(*) = { ok: ok?, pending: pending, warnings: warnings }
      end

      module_function

      # nome (ou código, ex.: BR39) de uma variação citado no título, quando o anúncio tem mais de uma variação
      def variation_in_title(title, ctx)
        return nil unless ctx.variations? && ctx.slots.size > 1 && title.present?

        Catalog::TitleVariation.cited(title, ctx.slots.map { |s| s[:name] }.compact_blank, brand: ctx.product.brand, line: ctx.product.line)
      end

      def call(pub, ctx)
        pending = []
        warnings = []
        add = ->(section, msg) { pending << { section: section, message: msg } }
        warn = ->(section, msg) { warnings << { section: section, message: msg } }
        d = pub.data

        account_checks(pub, ctx, add)
        category = d["category"].to_h
        add.("categoria", "Escolha a categoria do Mercado Livre.") if category["id"].blank?
        listing_checks(d, ctx, category, add, warn)
        description_checks(d["description"].to_s, add)
        package_checks(d["package"].to_h, add)
        warranty_checks(d["warranty"].to_h, add)
        attribute_checks(pub, ctx, category, add)
        regulatory_checks(d["regulatory"].to_h, category, add)
        promotion_checks(d["promotion"].to_h, add)
        photo_and_stock_checks(ctx, add, warn)

        Result.new(pending: pending, warnings: warnings)
      end

      def account_checks(pub, ctx, add)
        account = ctx.accounts.find { |a| a.id == pub.data["account_id"] }
        return add.("conta", "Conecte uma conta do Mercado Livre em Configurações › Contas.") if ctx.accounts.empty?
        return add.("conta", "Escolha a conta do Mercado Livre.") unless account
        return add.("conta", "A conta #{account.nickname} precisa ser autorizada de novo no Mercado Livre.") unless account.status == "active"

        add.("conta", "A autorização da conta #{account.nickname} não permite criar anúncios (falta o escopo de escrita).") unless Context.write_scope?(account)
      end

      def listing_checks(d, ctx, category, add, warn)
        listings = Array(d["listings"])
        return add.("anuncios", "Informe ao menos 1 anúncio.") if listings.empty?

        max = (category["max_title_length"].presence || TITLE_MAX).to_i.clamp(1, TITLE_MAX)
        seen_titles = {}
        ean_owner = {} # EAN => slot (o mesmo EAN não pode valer para variações diferentes)
        listings.each_with_index do |l, i|
          n = "Anúncio #{i + 1}"
          title = l["title"].to_s.squish
          if title.blank? then add.("anuncios", "#{n}: escreva o título.")
          elsif title.length > max then add.("anuncios", "#{n}: título com #{title.length} caracteres (máximo #{max}).")
          end
          norm = I18n.transliterate(title.downcase).gsub(/[^a-z0-9 ]/, " ").squish
          if norm.present? && seen_titles[norm]
            add.("anuncios", "#{n}: título igual ao do anúncio #{seen_titles[norm]} (o Mercado Livre inativa anúncios duplicados).")
          end
          seen_titles[norm] ||= i + 1
          # 16/12/2026: título que cita uma variação (ex.: "Br39 - Rosado Quente", vindo de um anúncio de uma variação só)
          # sai igual em todas as variações no Mercado Livre
          if (cited = variation_in_title(title, ctx))
            add.("anuncios", "#{n}: o título cita a variação #{cited}. Com várias variações, o Mercado Livre usa o mesmo título em todas; tire a variação do título.")
          end
          add.("anuncios", "#{n}: informe o preço.") unless l["price"].to_f.positive?
          add.("anuncios", "#{n}: escolha o tipo de anúncio.") unless CatalogPublication::LISTING_TYPES.key?(l["type"].to_s)

          in_listing = {}
          ctx.slots.each do |s|
            label = s[:name].present? ? "#{n}, #{s[:name]}" : n
            ean = l.dig("eans", s[:key]).to_s
            next if ean.blank? # EAN não é obrigatório (pedido do dono, 30/11/2026); se vier, precisa ser válido
            next add.("anuncios", "#{label}: EAN #{ean} inválido (dígito verificador não confere).") unless CatalogProduct.valid_gtin?(ean)

            add.("anuncios", "#{label}: EAN #{ean} repetido em outra variação deste anúncio.") if in_listing[ean]
            in_listing[ean] = true
            if ean_owner[ean] && ean_owner[ean] != s[:key]
              add.("anuncios", "#{label}: EAN #{ean} já usado em outra variação de outro anúncio.")
            end
            ean_owner[ean] ||= s[:key]
          end
        end
        reused = listings.flat_map { |l| l["eans"].to_h.values }.tally.select { |_, c| c > 1 }.keys
        attrs = Array(d.dig("category", "attributes"))
        if attrs.any? { |a| a["id"] == "GTIN" && a["required"] } && attrs.none? { |a| a["id"] == "EMPTY_GTIN_REASON" } &&
           listings.any? { |l| ctx.slots.any? { |s| l.dig("eans", s[:key]).blank? } }
          warn.("anuncios", "A categoria pede o EAN; sem ele o Mercado Livre pode recusar o anúncio (veja em \"Conferir no Mercado Livre\").")
        end
        warn.("anuncios", "Os mesmos EANs aparecem em mais de um anúncio: o Mercado Livre agrupa como o mesmo produto em condições de venda diferentes.") if reused.any?
      end

      def description_checks(text, add)
        return add.("descricao", "Escreva a descrição.") if text.strip.blank?

        add.("descricao", "A descrição tem marcação HTML (o Mercado Livre aceita só texto simples).") if text.match?(%r{</?(p|br|strong|b|i|em|ul|li|div|span|h[1-6])(\s[^>]*)?/?>}i)
        add.("descricao", "A descrição tem link ou endereço de site (o Mercado Livre não permite).") if text.match?(LINK)
        add.("descricao", "A descrição tem e-mail (o Mercado Livre não permite contatos).") if text.match?(EMAIL)
        add.("descricao", "A descrição parece ter telefone (o Mercado Livre não permite contatos).") if text.gsub(/\d+[.,]\d+/, "").match?(PHONE)
        add.("descricao", "A descrição tem emojis (use texto simples).") if text.match?(EMOJI)
      end

      def package_checks(p, add)
        dims = %w[width height length]
        add.("embalagem", "Informe largura, altura e comprimento da embalagem em centímetros inteiros.") unless dims.all? { |k| p[k].to_i.positive? }
        add.("embalagem", "Informe o peso da embalagem (kg).") unless p["weight"].to_f.positive?
        return unless p["extra"]

        f = p["final"].to_h
        unless dims.all? { |k| f[k].to_i.positive? } && f["weight"].to_f.positive?
          add.("embalagem", "Com caixa/proteção extra, informe as medidas e o peso finais do pacote.")
        end
      end

      def warranty_checks(w, add)
        return add.("garantia", "Escolha o tipo de garantia.") unless CatalogPublication::WARRANTY_TYPES.include?(w["type"].to_s)
        return if w["type"] == "sem"

        add.("garantia", "Informe o prazo da garantia.") unless w["time"].to_i.positive?
      end

      # obrigatórios da categoria: os que o Lunna preenche sozinho (marca, modelo, EAN, SKU, condição, embalagem, eixos
      # das variações) e os que o usuário preenche na tela
      def attribute_checks(pub, ctx, category, add)
        return if category["id"].blank?

        filled = MlPayload.filled_attribute_ids(pub, ctx)
        Array(category["attributes"]).select { |a| a["required"] }.each do |a|
          next if filled.include?(a["id"]) || a["id"].to_s.match?(/ANVISA|CONAMA/)

          add.("ficha", "Preencha \"#{a['name']}\" (obrigatório na categoria).")
        end
        axes = ctx.variations? ? Array(ctx.product.variation_axes) : []
        axes.each do |axis|
          add.("ficha", "Escolha o campo do Mercado Livre para a variação \"#{axis}\".") if pub.data.dig("variation_attributes", axis).blank?
          wrong = VariationFields.problem(category, axis, pub.data.dig("variation_attributes", axis))
          add.("ficha", wrong) if wrong
        end
      end

      def regulatory_checks(r, category, add)
        ids = Array(category["attributes"]).map { |a| a["id"].to_s }
        if ids.any? { |i| i.include?("ANVISA") } && r["anvisa"].blank? && !r["anvisa_na"]
          add.("regulatorio", "Informe o registro/notificação na Anvisa ou marque \"não se aplica\".")
        end
        if ids.any? { |i| i.include?("CONAMA") } && r["conama"].blank? && !r["conama_na"]
          add.("regulatorio", "Informe o Conama ou marque \"não se aplica\".")
        end
      end

      # mesmas regras da seção Promoções: margem mínima/máxima OU valor mínimo/máximo (vazio = padrão da empresa)
      def promotion_checks(pr, add)
        if pr["mode"] == "price"
          min, max = pr["min_price"], pr["max_price"]
          add.("promocao", "O valor mínimo da promoção precisa ser maior que zero.") if min && min.to_f <= 0
          add.("promocao", "O valor máximo precisa ser maior ou igual ao mínimo.") if min && max && max.to_f < min.to_f
        else
          min, max = pr["min_margin_pct"], pr["max_margin_pct"]
          [ min, max ].compact.each { |v| add.("promocao", "Margem de promoção fora do intervalo (−100% a 100%).") unless v.to_f > -100 && v.to_f < 100 }
          add.("promocao", "A margem máxima precisa ser maior ou igual à mínima.") if min && max && max.to_f < min.to_f
        end
      end

      def photo_and_stock_checks(ctx, add, warn)
        ctx.slots.each do |s|
          label = s[:name].present? ? "Variação #{s[:name]}" : "Produto"
          kept = ctx.kept_for(s[:key])
          add.("fotos", "#{label}: nenhuma foto para publicar (ao menos a capa).") if kept.empty?
          if kept.first && %w[ia arte].include?(kept.first.origin.to_s)
            warn.("fotos", "#{label}: a capa é uma cena ou arte; o Mercado Livre pede a capa com fundo limpo (branco).")
          end
          if kept.size > ctx.max_pictures
            warn.("fotos", "#{label}: #{kept.size} fotos escolhidas; o Mercado Livre aceita até #{ctx.max_pictures} — vão as #{ctx.max_pictures} primeiras.")
          end
          stock = ctx.stock_for(s[:key])
          if !stock.to_f.positive? && ctx.typed_stock(s[:key]).positive?
            nil # estoque a publicar informado na conferência
          elsif !stock.to_f.positive? && ctx.one_then_zero?
            warn.("estoque", "#{label}: sem estoque — vai com 1 unidade e o Lunna zera no Mercado Livre logo depois de publicar.")
          elsif !stock.to_f.positive?
            add.("estoque", "#{label}: sem estoque no Lunna.")
          end
          add.("anuncios", "#{label}: sem SKU no produto.") if s[:sku].blank?
        end
        return unless ctx.variations? && Catalog::Images::Gallery.color_product?(ctx.product)

        without = ctx.slots.reject { |s| ctx.photos.any? { |a| a.variation_key == s[:key] } }
        warn.("fotos", "Variações sem foto própria (vão com as fotos gerais): #{without.map { |s| s[:name] }.join(', ')}.") if without.any?
      end
    end
  end
end
