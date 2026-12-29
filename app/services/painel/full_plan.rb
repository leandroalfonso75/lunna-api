# "Montar envio Full" (16/12/2026, pedido do dono) — 1ª etapa: sugestão de envio ao Fulfillment do Mercado Livre para
# um ou mais anúncios da conta (as variações entram sozinhas: no modelo de produtos do ML cada variação é um anúncio da
# mesma família).
#
# Por variação:
#   ritmo/dia = base 30 dias: vendas de 30 dias ÷ 30; base 60 dias: o maior entre (30 d ÷ 30) e (60% dos 30 d + 40% dos 60 d)
#               (anúncio de catálogo perdendo: o menor entre esse ritmo e o dos últimos 7 dias; 27/12/2026)
# Anúncios que dividem o mesmo estoque do Full (tradicional + catálogo do mesmo produto) são uma linha só (27/12/2026).
#   meta      = ritmo × dias de cobertura, arredondada para cima, menos o que já está no Full e menos o que está a caminho
#               (envios ao Full registrados no Lunna e ainda não recebidos, `MlFullInbound.in_transit`; 26/12/2026)
#   enviar    = a meta, limitada ao estoque disponível (ERP ou Lunna, conforme a conta); sem venda e com estoque, 1 unidade
#               se o usuário pedir
#   falta     = meta − enviar (o que precisaria comprar)
# Só leitura: não grava nada no Lunna nem no ML.
module Painel
  class FullPlan
    COVERS = [ 15, 30, 45 ].freeze
    BASES = [ 30, 60 ].freeze
    ZONE = ActiveSupport::TimeZone["America/Sao_Paulo"]

    def self.call(account, item_ids:, cover_days: 30, base_days: 30, zero_sales: "skip", today: nil)
      new(account, item_ids, cover_days, base_days, zero_sales, today).call
    end

    def initialize(account, item_ids, cover_days, base_days, zero_sales, today)
      @account = account
      @company = account.company
      @item_ids = Array(item_ids).map(&:to_s).compact_blank.uniq.first(20_000)
      @cover = COVERS.include?(cover_days.to_i) ? cover_days.to_i : 30
      @base = BASES.include?(base_days.to_i) ? base_days.to_i : 30
      @one = zero_sales.to_s == "one"
      @today = today || ZONE.today
    end

    def call
      items = expand(@account.ml_items.where(item_id: @item_ids).to_a)
      skus = items.map(&:sku).compact_blank.uniq
      s7 = sales(items, 7)
      s30 = sales(items, 30)
      s60 = sales(items, 60)
      costs = Olist::UnitCost.for_skus(@company, skus, account: @account)
      stock = available(skus)
      transit = MlFullInbound.in_transit(@account)

      # anúncios que dividem o mesmo estoque do Full (tradicional + catálogo do mesmo produto) viram uma linha só
      # (27/12/2026): vendas somadas, No Full e A caminho contados uma vez
      rows = items.group_by { |it| stock_key(it) }.map do |_key, members|
        it = primary(members)
        rates = members.map { |m| rate_of(m, s7[m.item_id].to_i, s30[m.item_id].to_i, s60[m.item_id].to_i) }
        rate = rates.sum
        v30 = members.sum { |m| s30[m.item_id].to_i }
        v60 = members.sum { |m| s60[m.item_id].to_i }
        period = @base == 30 ? v30 : v60
        full = members.select { |m| m.logistic_type == "fulfillment" }.map { |m| m.available_quantity.to_i }.max.to_i
        avail = it.sku.present? ? stock[it.sku] : nil
        coming = members.sum { |m| transit[m.item_id].to_i }
        need = [ (rate * @cover).ceil - full - coming, 0 ].max
        need = 1 if @one && period.zero? && full.zero? && coming.zero? && avail.to_i.positive?
        send = [ [ need, avail.to_i ].min, 0 ].max
        cost = costs[it.sku]&.value&.to_f
        catalog = catalog_of(members)
        tags = []
        tags << "enviar" if send.positive?
        tags << "falta" if need > send
        tags << "sem_venda" if period.zero?
        tags << "negativo" if avail.to_i.negative?
        tags << "sem_sku" if it.sku.blank?
        tags << "a_caminho" if coming.positive?
        tags << "catalogo_perdendo" if catalog&.dig(:status) == "perdendo"
        { item_id: it.item_id, family_id: it.family_id, group: it.family_name.presence || it.title, title: it.title, sku: it.sku,
          thumbnail: it.thumbnail, status: it.status, logistic_type: it.logistic_type,
          sales_period: period, sales_30d: v30, sales_60d: v60, sales_7d: members.sum { |m| s7[m.item_id].to_i }, per_day: rate.round(2),
          full_stock: full, in_transit: coming, available: avail, suggested: send, send: send, missing: need - send, unit_cost: cost, tags: tags,
          full_status: full_status(members), catalog: catalog, inventory_id: inventory_of(it),
          listings: members.sort_by { |m| m.catalog_listing ? 1 : 0 }.map { |m| { item_id: m.item_id, title: m.title, catalog: m.catalog_listing == true } } }
      end
      rows.sort_by! { |r| [ r[:group].to_s, -r[:sales_period], r[:sku].to_s ] }

      { cover_days: @cover, base_days: @base, zero_sales: @one ? "one" : "skip", stock_source: @account.lunna_stock? ? "lunna" : "erp",
        rows: rows, summary: summary(rows) }
    end

    STATUS_ORDER = %w[nunca ja_esteve full].freeze

    # 1ª tela (16/12/2026, pedido do dono): os anúncios da conta com sugestão de envio, um por grupo de variações
    def self.candidates(account, cover_days: 30, base_days: 30, zero_sales: "skip")
      ids = account.ml_items.where(status: %w[active paused]).pluck(:item_id)
      plan = call(account, item_ids: ids, cover_days: cover_days, base_days: base_days, zero_sales: zero_sales)
      groups = plan[:rows].group_by { |r| r[:family_id].presence || r[:item_id] }.filter_map do |_key, rows|
        send = rows.sum { |r| r[:send] }
        next unless send.positive?

        first = rows.max_by { |r| r[:sales_period] }
        { item_id: first[:item_id], family_id: first[:family_id], title: first[:group], thumbnail: first[:thumbnail], variations: rows.size,
          sales_period: rows.sum { |r| r[:sales_period] }, full_stock: rows.sum { |r| r[:full_stock] }, in_transit: rows.sum { |r| r[:in_transit] }, available: rows.sum { |r| r[:available].to_i.clamp(0, Float::INFINITY) },
          suggested: send, missing: rows.sum { |r| r[:missing] }, logistic_type: first[:logistic_type],
          full_status: rows.map { |r| r[:full_status] }.max_by { |x| STATUS_ORDER.index(x) },
          catalog: rows.filter_map { |r| r[:catalog] }.min_by { |c| c[:status] == "perdendo" ? 0 : 1 },
          catalog_and_traditional: rows.any? { |r| r[:listings].size > 1 } }
      end
      { cover_days: plan[:cover_days], base_days: plan[:base_days], candidates: groups.sort_by { |g| -g[:suggested] } }
    end

    def self.summary(rows)
      { units: rows.sum { |r| r[:send].to_i }, variations: rows.count { |r| r[:send].to_i.positive? },
        missing: rows.sum { |r| r[:missing].to_i }, value: rows.sum { |r| r[:send].to_i * r[:unit_cost].to_f }.round(2),
        without_cost: rows.count { |r| r[:send].to_i.positive? && r[:unit_cost].nil? } }
    end

    private

    def summary(rows) = self.class.summary(rows)

    # o anúncio e as outras variações da mesma família (modelo de produtos do ML), e os anúncios do mesmo produto do
    # vendedor (tradicional + catálogo)
    def expand(items)
      families = items.map(&:family_id).compact_blank.uniq
      ups = items.map(&:user_product_id).compact_blank.uniq
      more = families.any? ? @account.ml_items.where(family_id: families).where.not(status: "closed").to_a : []
      more += @account.ml_items.where(user_product_id: ups).where.not(status: "closed").to_a if ups.any?
      (items + more).uniq(&:item_id).reject { |i| i.status == "closed" }
    end

    def inventory_of(item)
      refs = Array(item.inventory_refs)
      (refs.find { |r| r["sku"].present? && r["sku"] == item.sku } || refs.first)&.dig("inventory_id").presence
    end

    # mesmo estoque do Full: mesmo inventory_id; sem ele, mesmo produto do vendedor; senão o próprio anúncio
    def stock_key(item)
      inv = inventory_of(item)
      return "INV:#{inv}" if inv
      return "UP:#{item.user_product_id}" if item.user_product_id.present?

      "ITEM:#{item.item_id}"
    end

    # anúncio pelo qual o envio sai: o que está no Full, de preferência o tradicional, o mais vendido
    def primary(members)
      members.max_by { |m| [ m.logistic_type == "fulfillment" ? 1 : 0, m.catalog_listing ? 0 : 1, m.sold_quantity.to_i ] }
    end

    # ritmo de vendas por dia de um anúncio. Catálogo perdendo (27/12/2026, pedido do dono): o menor entre o ritmo do
    # período e o dos últimos 7 dias (sem venda em 7 dias, zero), porque sem ganhar o catálogo o anúncio vende menos
    def rate_of(item, v7, v30, v60)
      rate = @base == 30 ? v30 / 30.0 : [ v30 / 30.0, v30 / 30.0 * 0.6 + v60 / 60.0 * 0.4 ].max
      losing_catalog?(item) ? [ rate, v7 / 7.0 ].min : rate
    end

    def losing_catalog?(item) = item.catalog_listing == true && item.status == "active" && item.catalog_status == "competing"

    # full: algum anúncio no Full hoje; ja_esteve: algum tem o Código ML do Full (o ML cria ao entrar no Full e mantém);
    # nunca: nenhum
    def full_status(members)
      return "full" if members.any? { |m| m.logistic_type == "fulfillment" }
      return "ja_esteve" if members.any? { |m| inventory_of(m) }

      "nunca"
    end

    # Página do produto de catálogo no Mercado Livre, onde o anúncio vencedor aparece em destaque (botão "Ver catálogo").
    def catalog_url(product_id) = product_id.present? ? "https://www.mercadolivre.com.br/p/#{product_id}" : nil

    # situação do anúncio de catálogo (lida a cada 30 min, Ml::Sync::CatalogStatus): ganhando, perdendo ou fora do catálogo
    def catalog_of(members)
      cat = members.find { |m| m.catalog_listing == true && m.status == "active" }
      return nil unless cat

      status = { "winning" => "ganhando", "sharing_first_place" => "ganhando", "competing" => "perdendo" }[cat.catalog_status] || "fora"
      { item_id: cat.item_id, status: status, price: cat.price&.to_f, price_to_win: cat.catalog_price_to_win&.to_f,
        winner_price: cat.catalog_winner_price&.to_f, checked_at: cat.catalog_checked_at,
        product_id: cat.catalog_product_id, url: catalog_url(cat.catalog_product_id) }
    end

    def sales(items, days)
      from = (@today - days).in_time_zone(ZONE).beginning_of_day
      to = (@today - 1).in_time_zone(ZONE).end_of_day
      MlOrderItem.joins("JOIN ml_orders o ON o.order_id = ml_order_items.order_id")
                 .where(o: { ml_account_id: @account.id }).where.not(o: { status: %w[cancelled invalid] })
                 .where("o.date_created BETWEEN ? AND ?", from, to)
                 .where(item_id: items.map(&:item_id)).group(:item_id).sum(:quantity)
    end

    # estoque disponível por SKU: o do Lunna (conta no modo Lunna) ou o do ERP
    def available(skus)
      return {} if skus.empty?

      out = {}
      if @account.lunna_stock?
        @company.catalog_products.where(source: "lunna").find_each do |p|
          ledger = Stock::Ledger.for(p, @account)
          next if ledger == :erp

          out[p.sku] = Stock::Ledger.fifo(p, nil, ledger).balance.to_i if p.sku.present? && skus.include?(p.sku) && p.variations.empty?
          p.variations.each { |v| out[v["sku"]] = Stock::Ledger.fifo(p, v["key"], ledger).balance.to_i if skus.include?(v["sku"]) }
        end
      end
      rest = skus - out.keys
      if rest.any?
        OlistProduct.where(company_id: @company.id, sku: rest).where.not(status: "E")
                    .order(Arel.sql("olist_updated_at DESC NULLS LAST")).each { |o| out[o.sku] ||= o.stock_available.to_f.floor }
      end
      out
    end
  end
end
