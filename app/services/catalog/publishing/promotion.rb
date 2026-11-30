# "Anunciar / Publicar" (30/11/2026): promoção dos anúncios recém-publicados, conforme os critérios da tela.
#
#   1. Preço final = preço × (1 − %), com 2 casas.
#   2. Confere a margem com as regras de promoção do Lunna (impostos, despesas fixas, tarifa e frete do ML, custo do
#      Lunna): abaixo da margem mínima da empresa, ou com prejuízo, não entra.
#   3. Procura uma campanha do ML em que o anúncio já é candidato, ativa na data de início e que aceita esse preço.
#   4. Sem campanha compatível: cria uma campanha do vendedor (desconto em %) só se o usuário autorizou, do início ao fim
#      pedidos, em partes de até 14 dias (limite do ML); senão não cria nada e conta as opções encontradas.
# Anúncio que ainda não está ativo no ML (em revisão logo após publicar) fica para a próxima tentativa (o job repete).
module Catalog
  module Publishing
    class Promotion
      CAMPAIGN_MAX_DAYS = 14
      JOINABLE = %w[SELLER_CAMPAIGN DEAL MARKETPLACE_CAMPAIGN].freeze

      def self.call(pub, client:) = new(pub, client).call

      def initialize(pub, client)
        @pub = pub
        @client = client
        @ctx = Context.new(pub.catalog_product)
        @company = pub.company
        @rules = pub.data["promotion"].to_h
      end

      # => promotion_result { "state" => done|waiting|skipped, "items" => { item_id => {...} }, "campaigns" => [...] }
      def call
        out = @pub.promotion_result.deep_dup
        out["items"] ||= {}
        return finish(out.merge("state" => "skipped", "message" => "Promoção não pedida.")) unless @rules["active"]

        start = Date.iso8601(@rules["start"].to_s) rescue Time.current.to_date
        waiting = false
        each_item do |listing, slot_key, item_id|
          row = (out["items"][item_id] ||= {})
          next if %w[aplicada sem_margem sem_opcao].include?(row["state"])

          final = (listing["price"].to_f * (1 - @rules["percent"].to_f / 100.0)).round(2)
          row.merge!("price" => listing["price"].to_f, "final_price" => final)
          check = margin_check(listing, slot_key, final)
          row["margin_pct"] = check[:margin_pct]
          if check[:error]
            row.merge!("state" => "sem_margem", "message" => check[:error])
            next
          end

          status = (@client.item_info(item_id)["status"] rescue nil)
          unless status == "active"
            waiting = true
            row.merge!("state" => "aguardando", "message" => "O anúncio ainda não está ativo no Mercado Livre (#{status || 'sem resposta'}); tento de novo em alguns minutos.")
            next
          end

          offers = Array((@client.item_promotions(item_id) rescue []))
          offer = compatible(offers, start, final)
          if offer
            join(item_id, offer["id"], offer["type"], final, row, "campanha #{offer['name'].presence || offer['id']}")
          elsif @rules["new_campaign"]
            campaign = (out["campaigns"] ||= create_campaigns(start)).first
            if campaign && campaign["id"]
              join(item_id, campaign["id"], "SELLER_CAMPAIGN", final, row, "nova campanha #{campaign['name']}")
            else
              row.merge!("state" => "erro", "message" => out["campaigns"]&.first&.dig("error") || "Não foi possível criar a campanha.")
            end
          else
            options = offers.select { |o| o["status"] == "candidate" }.map { |o| [ o["name"].presence || o["type"], o["start_date"].to_s.first(10), o["finish_date"].to_s.first(10) ].join(" · ") }
            row.merge!("state" => "sem_opcao", "options" => options,
                       "message" => options.any? ? "Nenhuma campanha do ML aceita #{format('%.0f', @rules['percent'].to_f)}% na data de início. Opções: #{options.join('; ')}." :
                                                   "O anúncio não é candidato a nenhuma campanha do ML agora e a criação de campanha não foi autorizada.")
          end
        end
        finish(out.merge("state" => waiting ? "waiting" : "done"))
      end

      # Margem com o preço final (mesma conta das promoções do Lunna, antes de Ads): preço − custo − tarifa − frete −
      # impostos − despesas fixas.
      def margin_check(listing, slot_key, final)
        cost = @ctx.cost_for(slot_key)
        return { error: "Sem custo do produto no Lunna: a margem não pode ser conferida, a promoção não foi aplicada." } unless cost.to_f.positive?

        type = CatalogPublication::LISTING_TYPES.fetch(listing["type"].to_s, "gold_special")
        fee_data = @client.listing_prices(price: final, listing_type_id: type, category_id: @pub.data.dig("category", "id"))
        fee_data = fee_data.first if fee_data.is_a?(Array)
        fee = fee_data.to_h["sale_fee_amount"].to_f
        ship = @pub.data.dig("shipping", "free") ? shipping_cost(final, type) : 0.0
        tax = final * @company.tax_pct.to_f / 100.0
        fixed = final * @company.fixed_expenses_pct.to_f / 100.0
        profit = final - cost.to_f - fee - ship - tax - fixed
        margin = (profit / final * 100.0).round(2)
        min = @company.min_margin_pct.to_f
        return { margin_pct: margin, error: format("Com %.0f%% de desconto o anúncio daria prejuízo (margem %.1f%%).", @rules["percent"].to_f, margin) } if profit.negative?
        return { margin_pct: margin, error: format("Margem de %.1f%% com o desconto, abaixo da mínima da empresa (%.1f%%).", margin, min) } if margin < min - 0.01

        { margin_pct: margin }
      rescue Ml::Client::Error => e
        { error: "Não foi possível consultar a tarifa do Mercado Livre para conferir a margem: #{MlErrors.from_error(e)}" }
      end

      private

      def each_item
        @pub.listings.each do |listing|
          r = @pub.results[listing["key"]].to_h
          next unless r["status"] == "publicado"

          r["items"].to_h.each do |slot_key, item|
            yield listing, (slot_key == "anuncio" ? @ctx.slots.first[:key] : slot_key), item["id"] if item["id"].present?
          end
        end
      end

      def compatible(offers, start, final)
        offers.find do |o|
          next false unless o["status"] == "candidate" && JOINABLE.include?(o["type"].to_s)

          from = (Date.parse(o["start_date"].to_s) rescue nil)
          to = (Date.parse(o["finish_date"].to_s) rescue nil)
          next false unless from && to && from <= start && start <= to

          min = o["min_discounted_price"].to_f
          max = o["max_discounted_price"].to_f
          (min.zero? || final >= min - 0.005) && (max.zero? || final <= max + 0.005)
        end
      end

      def join(item_id, promotion_id, type, final, row, label)
        @client.join_promotion(item_id, { promotion_id: promotion_id, promotion_type: type, deal_price: final })
        row.merge!("state" => "aplicada", "promotion_id" => promotion_id, "message" => "Entrou na #{label} por #{format('R$ %.2f', final).tr('.', ',')}.")
      rescue Ml::Client::Error => e
        row.merge!("state" => "erro", "message" => MlErrors.from_error(e))
      end

      # campanhas do início ao fim em partes de até 14 dias
      def create_campaigns(start)
        finish = (Date.iso8601(@rules["end"].to_s) rescue start + (CAMPAIGN_MAX_DAYS - 1))
        parts = []
        from = start
        while from <= finish
          to = [ from + (CAMPAIGN_MAX_DAYS - 1), finish ].min
          parts << [ from, to ]
          from = to + 1
        end
        name_base = "Lunna #{@ctx.product.name.to_s.first(24)}".squish
        parts.map.with_index do |(from_d, to_d), i|
          name = "#{name_base} #{from_d.strftime('%d/%m')}#{parts.size > 1 ? " (#{i + 1})" : ''}"
          created = @client.create_seller_campaign(name: name, start_date: "#{from_d.iso8601}T00:00:00", finish_date: "#{to_d.iso8601}T23:59:59")
          { "id" => created["id"], "name" => name, "start" => from_d.iso8601, "end" => to_d.iso8601 }
        rescue Ml::Client::Error => e
          { "id" => nil, "name" => name, "start" => from_d.iso8601, "end" => to_d.iso8601, "error" => MlErrors.from_error(e) }
        end
      end

      def shipping_cost(price, type)
        p = @pub.data["package"].to_h
        src = p["extra"] ? p["final"].to_h : p
        dims = "#{src['height'].to_i}x#{src['width'].to_i}x#{src['length'].to_i},#{(src['weight'].to_f * 1000).round}"
        data = @client.shipping_free_estimate(@pub.ml_account.seller_id, dimensions: dims, item_price: price, listing_type_id: type)
        data.dig("coverage", "all_country", "list_cost").to_f
      rescue Ml::Client::Error
        0.0
      end

      def finish(out)
        out["checked_at"] = Time.current.iso8601
        @pub.update_columns(promotion_result: out, updated_at: Time.current)
        out
      end
    end
  end
end
