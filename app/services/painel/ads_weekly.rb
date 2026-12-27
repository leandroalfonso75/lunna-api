# Evolução semanal de uma campanha (27/12/2026, pedido do usuário, no estilo do print de um concorrente): 4 semanas de
# 7 dias terminando hoje ("28 / 21 dias" … "7 / 0 dias") e o total de 28 dias, para a campanha inteira e para cada
# anúncio dela, agrupado pelo anúncio pai (família) como na lista de anúncios. Independe do período do topo da tela.
#
# Em cada semana: investimento, vendas por Ads, ACOS, ROAS e TACOS, e a tendência do investimento contra a semana
# anterior (a 1ª semana compara com a semana antes dela, que também está guardada).
#   Campanha: ml_ad_daily_metrics (as mesmas linhas da lista de campanhas).
#   Anúncio: ml_ad_item_dailies com o campaign_id da campanha (só o gasto feito nela).
#   TACOS = investimento ÷ faturamento total dos anúncios na semana (Ads + orgânico), pelas vendas reais (pedidos não
#   cancelados, como em Vendas: quantidade × preço unitário). Um anúncio só conta numa semana em que esteve na campanha
#   (teve linha diária nela, ou não teve linha em nenhuma campanha e está nela hoje). Sem faturamento, ou sem nenhum
#   pedido lido no período, o TACOS fica nulo ("—").
module Painel
  class AdsWeekly
    WEEKS = 4
    DAYS = 7
    CANCELLED = %w[cancelled invalid].freeze

    def self.call(account, campaign_id, today: Date.current)
      new(account, campaign_id, today).call
    end

    def initialize(account, campaign_id, today)
      @account = account
      @campaign_id = campaign_id.to_i
      @today = today
    end

    def call
      campaign = @account.ml_ad_campaigns.find_by(campaign_id: @campaign_id)
      return nil unless campaign

      weeks_meta = windows.drop(1).map { |w| w.slice(:label, :from, :to).transform_values { |v| v.is_a?(Date) ? v.iso8601 : v } }
      {
        campaign: { id: campaign.campaign_id, name: campaign.name },
        account: @account.nickname,
        weeks: weeks_meta,
        total: { label: "#{WEEKS * DAYS} dias", from: windows[1][:from].iso8601, to: @today.iso8601 },
        days_missing: days_missing,
        tacos_available: orders_loaded?,
        summary: row_cells(campaign_daily, campaign_revenue),
        rows: item_rows
      }
    end

    private

    # Janela 0 = a semana antes da 1ª (só para a seta da 1ª semana); 1..4 = as colunas da tela, da mais antiga à de hoje.
    def windows
      @windows ||= (0..WEEKS).map do |k|
        to = @today - (DAYS * (WEEKS - k))
        { from: to - (DAYS - 1), to: to, label: "#{DAYS * (WEEKS - k + 1)} / #{DAYS * (WEEKS - k)} dias" }
      end
    end

    def range = windows.first[:from]..@today

    def week_index(date)
      windows.index { |w| date.between?(w[:from], w[:to]) }
    end

    # Dias das 4 semanas cujo gasto por anúncio ainda não foi lido (ml_ad_day_syncs); a tela avisa.
    def days_missing
      from = windows[1][:from]
      (WEEKS * DAYS) - @account.ml_ad_day_syncs.where(date: from..@today).count
    end

    def orders_loaded?
      @orders_loaded ||= MlOrder.where(ml_account_id: @account.id, date_created: day_start(windows[1][:from])..day_end(@today)).exists?
    end

    # { semana => { cost:, total_amount:, units: } } a partir de linhas { date:, cost:, total_amount:, units: }
    def bucket(rows)
      rows.each_with_object(Hash.new { |h, k| h[k] = { cost: 0.0, total_amount: 0.0, units: 0 } }) do |r, acc|
        i = week_index(r[:date])
        next unless i

        acc[i][:cost] += r[:cost].to_f
        acc[i][:total_amount] += r[:total_amount].to_f
        acc[i][:units] += r[:units].to_i
      end
    end

    def campaign_daily
      @account.ml_ad_daily_metrics.where(campaign_id: @campaign_id, date: range)
              .pluck(:date, :cost, :total_amount, :units)
              .map { |date, cost, amount, units| { date: date, cost: cost, total_amount: amount, units: units } }
    end

    # --- anúncios ---

    def members
      @members ||= begin
        current = @account.ml_ad_items.where(campaign_id: @campaign_id).to_a
        ids = (current.map(&:item_id) + item_dailies.map { |r| r[:item_id] }).uniq
        others = ids - current.map(&:item_id)
        extra = others.any? ? @account.ml_ad_items.where(item_id: others).to_a : []
        known = (current + extra).index_by(&:item_id)
        current_ids = current.to_set(&:item_id)
        listings = @account.ml_items.where(item_id: ids - known.keys).index_by(&:item_id)
        ids.map { |id| { item_id: id, ad: known[id], listing: listings[id], current: current_ids.include?(id) } }
      end
    end

    def item_dailies
      @item_dailies ||= MlAdItemDaily.where(ml_account_id: @account.id, campaign_id: @campaign_id, date: range)
                                     .pluck(:item_id, :date, :cost, :total_amount, :units)
                                     .map { |id, date, cost, amount, units| { item_id: id, date: date, cost: cost, total_amount: amount, units: units } }
    end

    # Semanas em que cada anúncio teve gasto em alguma campanha: { item_id => { semana => [campaign_ids] } }
    def presence
      @presence ||= MlAdItemDaily.where(ml_account_id: @account.id, item_id: members.map { |m| m[:item_id] }, date: range)
                                 .pluck(:item_id, :date, :campaign_id)
                                 .each_with_object(Hash.new { |h, k| h[k] = Hash.new { |hh, kk| hh[kk] = [] } }) do |(id, date, cid), acc|
        i = week_index(date)
        acc[id][i] << cid if i
      end
    end

    def in_campaign?(member, week)
      seen = presence.dig(member[:item_id], week)
      seen.present? ? seen.include?(@campaign_id) : member[:current]
    end

    # Faturamento real (pedidos não cancelados) por anúncio e semana: { item_id => { semana => valor } }
    def revenue
      @revenue ||= MlOrderItem.joins("JOIN ml_orders o ON o.order_id = ml_order_items.order_id")
                              .where(o: { ml_account_id: @account.id }).where.not(o: { status: CANCELLED })
                              .where(item_id: members.map { |m| m[:item_id] })
                              .where("o.date_created BETWEEN ? AND ?", day_start(windows.first[:from]), day_end(@today))
                              .pluck("ml_order_items.item_id", "o.date_created", "ml_order_items.quantity", "ml_order_items.unit_price")
                              .each_with_object(Hash.new { |h, k| h[k] = Hash.new(0.0) }) do |(id, at, qty, price), acc|
        i = week_index(at.in_time_zone(zone).to_date)
        acc[id][i] += qty.to_i * price.to_f if i
      end
    end

    def member_revenue(member)
      (0..WEEKS).to_h { |i| [ i, in_campaign?(member, i) ? revenue.dig(member[:item_id], i).to_f : 0.0 ] }
    end

    def campaign_revenue
      members.each_with_object(Hash.new(0.0)) do |m, acc|
        member_revenue(m).each { |i, v| acc[i] += v }
      end
    end

    def item_rows
      dailies = item_dailies.group_by { |r| r[:item_id] }
      skus = Painel::ItemSkus.for(@account, members.map { |m| m[:item_id] })
      entries = members.map do |m|
        { member: m, rows: dailies[m[:item_id]] || [], revenue: member_revenue(m), skus: skus[m[:item_id]] || [] }
      end
      entries.group_by { |e| family_of(e[:member]).presence || [ :item, e[:member][:item_id] ] }
             .map { |_, list| list.size == 1 ? single_row(list.first) : parent_row(list) }
             .sort_by { |r| [ -r[:total][:cost], -r[:total][:total_amount], r[:title].to_s ] }
    end

    def family_of(member) = member[:ad]&.family_id || member[:listing]&.family_id

    def single_row(entry)
      m = entry[:member]
      source = m[:ad] || m[:listing]
      {
        key: m[:item_id], group: false, item_id: m[:item_id], family_id: family_of(m), title: source&.title,
        thumbnail: source&.thumbnail, permalink: source&.permalink, skus: entry[:skus], in_campaign: m[:current],
        variations_count: 1, variations: []
      }.merge(row_cells(entry[:rows], entry[:revenue]))
    end

    def parent_row(list)
      variations = list.map { |e| single_row(e) }.sort_by { |v| [ -v[:total][:cost], v[:item_id] ] }
      lead = variations.find { |v| v[:thumbnail].present? } || variations.first
      first = list.first[:member]
      revenue = list.each_with_object(Hash.new(0.0)) { |e, acc| e[:revenue].each { |i, v| acc[i] += v } }
      {
        key: "#{family_of(first)}", group: true, item_id: nil, family_id: family_of(first),
        title: (first[:ad]&.family_name || first[:listing]&.family_name).presence || lead[:title],
        thumbnail: lead[:thumbnail], permalink: lead[:permalink], skus: variations.flat_map { |v| v[:skus] }.uniq,
        in_campaign: variations.any? { |v| v[:in_campaign] }, variations_count: variations.size, variations: variations
      }.merge(row_cells(list.flat_map { |e| e[:rows] }, revenue))
    end

    # Células das 4 semanas e do total, com as derivadas recalculadas sobre as somas.
    def row_cells(rows, revenue)
      sums = bucket(rows)
      cells = (0..WEEKS).map { |i| cell(sums[i], revenue[i].to_f) }
      weeks = (1..WEEKS).map do |i|
        prev = cells[i - 1][:cost]
        trend = if cells[i][:cost] > prev then "up" elsif cells[i][:cost] < prev then "down" end
        cells[i].merge(trend: trend)
      end
      total = (1..WEEKS).each_with_object({ cost: 0.0, total_amount: 0.0, units: 0 }) do |i, acc|
        acc[:cost] += sums[i][:cost]
        acc[:total_amount] += sums[i][:total_amount]
        acc[:units] += sums[i][:units]
      end
      { weeks: weeks, total: cell(total, (1..WEEKS).sum { |i| revenue[i].to_f }) }
    end

    def cell(sums, revenue)
      cost = sums[:cost].to_f.round(2)
      amount = sums[:total_amount].to_f.round(2)
      {
        cost: cost, total_amount: amount, units: sums[:units].to_i, revenue: revenue.round(2),
        acos: amount.positive? ? (cost / amount * 100).round(2) : nil,
        roas: cost.positive? ? (amount / cost).round(2) : nil,
        tacos: orders_loaded? && revenue.positive? ? (cost / revenue * 100).round(2) : nil
      }
    end

    def zone = ActiveSupport::TimeZone["America/Sao_Paulo"]
    def day_start(date) = zone.local(date.year, date.month, date.day)
    def day_end(date) = day_start(date).end_of_day
  end
end
