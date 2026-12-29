# Seção Ads: resumo, série diária, campanhas e anúncios de Product Ads do Mercado Livre.
#
# Métricas derivadas (sempre recalculadas aqui, nunca somadas entre campanhas):
#   ACOS = investimento ÷ vendas por ads × 100      ROAS = vendas por ads ÷ investimento
#   CTR = cliques ÷ impressões × 100                CPC = investimento ÷ cliques
#   Conversão = unidades vendidas por ads ÷ cliques × 100
module Painel
  class AdsQuery
    # "mtd" = mês até hoje (do dia 1º do mês corrente até hoje); os demais são dias corridos até hoje
    PRESETS = { "today" => 1, "yesterday" => 1, "7d" => 7, "mtd" => 31, "30d" => 30, "60d" => 60, "90d" => 90 }.freeze
    STORED_ITEM_WINDOWS = %w[7d 30d 90d].freeze
    DEFAULT_PERIOD = "30d"
    MAX_DAYS = 90
    PER_PAGES = [ 25, 50, 100 ].freeze
    ITEM_SORTS = %w[cost total_amount acos roas clicks prints units organic_units real_units cost_per_real_sale title price campaign].freeze
    # Campos que, na lista de anúncios, vêm das linhas diárias (ml_ad_item_dailies, as mesmas da seção Vendas); anúncio
    # sem linha no período = zero
    DAILY_ZERO = { "cost" => 0.0, "clicks" => 0, "prints" => 0, "total_amount" => 0.0, "units_quantity" => 0 }.freeze
    MIN_COST_TO_FLAG = 10.0

    CAMPAIGN_STATUS = {
      "active" => [ "Ativa", "ok" ], "paused" => [ "Pausada", "warn" ], "hold" => [ "Em espera", "warn" ],
      "idle" => [ "Sem anúncios", "neutral" ], "delegated" => [ "Delegada", "neutral" ],
      "removed" => [ "Removida no ML", "neutral" ]
    }.freeze

    STRATEGIES = {
      "PROFITABILITY" => "Rentabilidade", "INCREASE" => "Crescimento", "VISIBILITY" => "Visibilidade", "AUTOMATIC" => "Automática"
    }.freeze

    METRIC_FIELDS = {
      "clicks" => :clicks, "prints" => :prints, "cost" => :cost, "total_amount" => :total_amount,
      "direct_amount" => :direct_amount, "indirect_amount" => :indirect_amount, "units" => :units,
      "direct_units" => :direct_units, "indirect_units" => :indirect_units, "organic_units" => :organic_units,
      "organic_amount" => :organic_amount
    }.freeze

    def self.call(account, params)
      new(account, params).call
    end

    def self.items(account, params)
      new(account, params).items
    end

    def initialize(account, params)
      @account = account
      @params = params
      @today = Date.current
    end

    def call
      from, to = window
      rows = daily_rows(from, to)
      campaigns = @account.ml_ad_campaigns.to_a
      by_campaign = rows.group_by(&:campaign_id)

      {
        period: { from: from.iso8601, to: to.iso8601, preset: preset_key, days: (to - from).to_i + 1 },
        summary: derive(sum(rows)),
        previous: previous_summary(from, to),
        daily: daily_series(rows, from, to),
        campaigns: campaigns.map { |c| campaign_payload(c, by_campaign[c.campaign_id] || []) }
          .sort_by { |c| [ c[:status][:key] == "active" ? 0 : 1, -c[:metrics][:cost] ] },
        sync: sync_info
      }
    end

    # Lista de anúncios (27/11/2026, pedido do usuário): investimento, cliques, impressões, vendas atribuídas e receita
    # vêm das linhas diárias do período (as mesmas da seção Vendas), para o gasto bater entre as duas telas; antes vinham
    # do total pronto do ML gravado na última leitura (defasado em horas). A divisão orgânica/direta/indireta segue a do
    # ML (total gravado ou consulta na hora). Vendas reais = unidades vendidas do anúncio no período (pedidos não
    # cancelados, mesmo critério de Vendas) e Ads por venda real = investimento ÷ vendas reais.
    def items
      stored_key = preset_key if STORED_ITEM_WINDOWS.include?(preset_key)
      live = stored_key.nil?
      live_metrics = live ? live_item_metrics(*window) : nil
      daily = daily_item_metrics(*window)
      real = real_units(*window)
      campaigns = @account.ml_ad_campaigns.index_by(&:campaign_id)
      scope = @account.ml_ad_items
      scope = scope.where(campaign_id: @params[:campaign_id]) if @params[:campaign_id].present?
      ads = scope.to_a
      skus = Painel::ItemSkus.for(@account, ads.map(&:item_id))

      children = ads.map do |item|
        raw = live ? (live_metrics&.dig(item.item_id) || {}) : (item.metrics[stored_key] || {})
        raw = raw.merge(daily[item.item_id] || DAILY_ZERO) if daily
        item_payload(item, raw, campaigns, real_units: real[item.item_id].to_i, skus: skus[item.item_id] || [])
      end
      rows = with_other_campaigns(group_by_parent(ads.zip(children), campaigns), campaigns)
      rows = rows.select { |r| r[:status] == @params[:status].to_s } if %w[active paused].include?(@params[:status].to_s)
      rows = apply_search(rows)
      rows = rows.select { |r| r[:flag] && r[:flag][:key] == @params[:flag].to_s } if @params[:flag].present?
      sorted = sort_items(rows)
      page, per = paging

      {
        window: stored_key || "custom", live: live, live_error: live && live_metrics.nil?, daily: !daily.nil?, items: sorted.slice((page - 1) * per, per) || [], total: sorted.size, page: page, per_page: per,
        ads_total: rows.sum { |r| r[:variations_count] },
        sort: item_sort, dir: item_dir,
        totals: totals_with_real(rows),
        flags: rows.filter_map { |r| r[:flag]&.dig(:key) }.tally
      }
    end

    private

    # --- período ---

    def preset_key
      return "custom" if custom_dates?

      PRESETS.key?(@params[:period].to_s) ? @params[:period].to_s : DEFAULT_PERIOD
    end

    def custom_dates?
      parse_date(@params[:from]) && parse_date(@params[:to])
    end

    def parse_date(value)
      Date.iso8601(value.to_s)
    rescue ArgumentError
      nil
    end

    def window
      earliest = @today - (MAX_DAYS - 1)
      if custom_dates?
        from = [ parse_date(@params[:from]), earliest ].max
        to = [ parse_date(@params[:to]), @today ].min
        return [ from, [ to, from ].max ]
      end

      return [ @today, @today ] if preset_key == "today"
      return [ @today - 1, @today - 1 ] if preset_key == "yesterday"
      return [ @today.beginning_of_month, @today ] if preset_key == "mtd"

      [ @today - (PRESETS.fetch(preset_key) - 1), @today ]
    end

    # --- métricas ---

    def daily_rows(from, to)
      @account.ml_ad_daily_metrics.where(date: from..to).to_a
    end

    def sum(rows)
      METRIC_FIELDS.each_with_object({}) { |(key, attr), acc| acc[key.to_sym] = rows.sum { |r| r.public_send(attr).to_f } }
    end

    def sum_hashes(hashes)
      %i[clicks prints cost total_amount direct_amount indirect_amount units direct_units indirect_units organic_units
         organic_amount].index_with { |key| hashes.sum { |h| h[key].to_f } }
    end

    def derive(m)
      cost = m[:cost].to_f
      amount = m[:total_amount].to_f
      clicks = m[:clicks].to_f
      prints = m[:prints].to_f
      m.merge(
        clicks: m[:clicks].to_i, prints: m[:prints].to_i, units: m[:units].to_i,
        cost: cost.round(2), total_amount: amount.round(2),
        acos: amount.positive? ? (cost / amount * 100).round(2) : nil,
        roas: cost.positive? ? (amount / cost).round(2) : nil,
        ctr: prints.positive? ? (clicks / prints * 100).round(2) : nil,
        cpc: clicks.positive? ? (cost / clicks).round(2) : nil,
        cvr: clicks.positive? ? (m[:units].to_f / clicks * 100).round(2) : nil
      )
    end

    def previous_summary(from, to)
      days = (to - from).to_i + 1
      prev_to = from - 1
      prev_from = prev_to - (days - 1)
      return nil if prev_from < @today - (MAX_DAYS - 1)

      rows = daily_rows(prev_from, prev_to)
      return nil if rows.empty?

      derive(sum(rows))
    end

    def daily_series(rows, from, to)
      by_date = rows.group_by(&:date)
      (from..to).map do |date|
        day = by_date[date] || []
        { date: date.iso8601, cost: day.sum { |r| r.cost.to_f }.round(2), total_amount: day.sum { |r| r.total_amount.to_f }.round(2),
          clicks: day.sum(&:clicks), units: day.sum(&:units) }
      end
    end

    def campaign_payload(campaign, rows)
      metrics = derive(sum(rows))
      label, tone = CAMPAIGN_STATUS.fetch(campaign.status, [ campaign.status.to_s, "neutral" ])
      {
        id: campaign.campaign_id, name: campaign.name, status: { key: campaign.status, label: label, tone: tone },
        strategy: STRATEGIES.fetch(campaign.strategy, campaign.strategy), channel: campaign.channel,
        acos_target: campaign.acos_target&.to_f, roas_target: campaign.roas_target&.to_f,
        daily_budget: (campaign.budget || campaign.daily_budget)&.to_f, daily_cap: campaign.daily_budget&.to_f, budget: campaign.budget&.to_f, automatic_budget: campaign.automatic_budget,
        date_created: campaign.date_created, last_updated: campaign.last_updated,
        metrics: metrics, acos_state: acos_state(metrics[:acos], campaign.acos_target&.to_f, metrics[:cost]),
        ads_count: ads_counts[campaign.campaign_id].to_i,
        daily: daily_series(rows, window.first, window.last).map { |d| d.slice(:date, :cost, :total_amount) }
      }
    end

    def ads_counts
      @ads_counts ||= @account.ml_ad_items.group(:campaign_id).count
    end

    # ok = dentro da meta, warn = até 20% acima, bad = acima disso (sem meta ou sem venda: neutral/bad)
    def acos_state(acos, target, cost)
      return "neutral" if cost.to_f <= 0
      return "bad" if acos.nil?
      return "neutral" if target.nil? || target.zero?

      if acos <= target then "ok"
      elsif acos <= target * 1.2 then "warn"
      else "bad"
      end
    end

    # --- anúncios ---

    # Períodos que não estão guardados por anúncio (hoje, ontem, 60 dias e datas escolhidas) são
    # consultados no Mercado Livre na hora e ficam 5 minutos em cache.
    def live_item_metrics(from, to)
      Rails.cache.fetch([ "ads-live-items", @account.id, from.iso8601, to.iso8601 ], expires_in: 5.minutes, skip_nil: true) do
        Ml::OAuth.refresh!(@account)
        Ml::Sync::Ads.live_items(Ml::Client.new(access_token: @account.access_token), @account, from, to)
      end
    rescue Ml::OAuth::Error, Ml::Client::Error
      nil
    end

    # Soma por anúncio das linhas diárias do período; nil se algum dia do período ainda não foi lido (aí fica o total do ML).
    def daily_item_metrics(from, to)
      return nil if @account.ml_ad_day_syncs.where(date: from..to).count < (to - from).to_i + 1

      MlAdItemDaily.where(ml_account_id: @account.id, date: from..to).group(:item_id)
        .pluck(:item_id, Arel.sql("SUM(cost)"), Arel.sql("SUM(clicks)"), Arel.sql("SUM(prints)"), Arel.sql("SUM(total_amount)"), Arel.sql("SUM(units)"))
        .to_h { |id, cost, clicks, prints, amount, units| [ id, { "cost" => cost.to_f, "clicks" => clicks.to_i, "prints" => prints.to_i, "total_amount" => amount.to_f, "units_quantity" => units.to_i } ] }
    end

    # Unidades realmente vendidas de cada anúncio no período (pedidos não cancelados), como em Vendas.
    def real_units(from, to)
      zone = ActiveSupport::TimeZone["America/Sao_Paulo"]
      MlOrderItem.joins("JOIN ml_orders o ON o.order_id = ml_order_items.order_id")
        .where(o: { ml_account_id: @account.id }).where.not(o: { status: %w[cancelled invalid] })
        .where("o.date_created BETWEEN ? AND ?", zone.local(from.year, from.month, from.day), zone.local(to.year, to.month, to.day).end_of_day)
        .group("ml_order_items.item_id").sum("ml_order_items.quantity")
    end

    def totals_with_real(rows)
      sum_metrics(rows.map { |r| r[:metrics] })
    end

    # Soma as métricas de vários anúncios (pai ou rodapé) e recalcula as derivadas sobre as somas, nunca somando ACOS/ROAS.
    def sum_metrics(list)
      totals = derive(sum_hashes(list))
      real = list.sum { |m| m[:real_units].to_i }
      totals.merge(real_units: real, cost_per_real_sale: real.positive? ? (totals[:cost] / real).round(2) : nil)
    end

    # Agrupamento pelo anúncio pai (27/12/2026, pedido do usuário): no ML não dá para pôr só algumas variações numa
    # campanha, entra o anúncio pai inteiro (a família, `family_id`), com todas as variações (cada uma é um MLB próprio).
    # Uma linha por pai e campanha, com as métricas somadas das variações; sem família ou com uma variação só, linha simples.
    # A chave inclui a campanha porque o anúncio de catálogo da mesma família pode estar em outra campanha.
    def group_by_parent(pairs, campaigns)
      pairs.group_by { |item, _| item.family_id.present? ? [ item.family_id, item.campaign_id ] : [ :item, item.item_id ] }.map do |_, list|
        payloads = list.map(&:last)
        next payloads.first.merge(key: payloads.first[:item_id], group: false, variations_count: 1, variations: []) if list.size == 1

        parent_payload(list, campaigns)
      end
    end

    # Coluna "Campanha" (29/12/2026): o anúncio pai inteiro fica numa campanha, mas o anúncio de catálogo da mesma família
    # pode estar em outra; a linha avisa em quais outras campanhas a família também está (`other_campaigns`).
    def with_other_campaigns(rows, campaigns)
      families = rows.filter_map { |r| r[:family_id].presence }.uniq
      return rows.map { |r| r.merge(other_campaigns: []) } if families.empty?

      by_family = @account.ml_ad_items.where(family_id: families).distinct.pluck(:family_id, :campaign_id)
                          .group_by(&:first).transform_values { |pairs| pairs.map(&:last).uniq }
      rows.map do |row|
        ids = Array(by_family[row[:family_id]]) - [ row[:campaign][:id] ]
        others = ids.map do |id|
          { id: id, name: campaigns[id]&.name || "Campanha encerrada", status: campaigns[id]&.status, status_label: campaign_status_label(campaigns[id]) }
        end
        row.merge(other_campaigns: others.sort_by { |c| c[:name].to_s })
      end
    end

    def campaign_status_label(campaign)
      campaign ? CAMPAIGN_STATUS.fetch(campaign.status, [ campaign.status.to_s ]).first : nil
    end

    def parent_payload(list, campaigns)
      first = list.first.first
      variations = list.map(&:last).sort_by { |v| [ -v[:metrics][:cost], v[:item_id] ] }
      metrics = sum_metrics(variations.map { |v| v[:metrics] })
      statuses = variations.map { |v| v[:status] }
      status = %w[active paused].find { |s| statuses.include?(s) } || statuses.first
      campaign = campaigns[first.campaign_id]
      prices = variations.filter_map { |v| v[:price] }
      lead = variations.find { |v| v[:thumbnail].present? } || variations.first
      {
        key: "#{first.family_id}:#{first.campaign_id}", group: true, family_id: first.family_id, item_id: nil,
        title: first.family_name.presence || lead[:title], thumbnail: lead[:thumbnail], permalink: lead[:permalink],
        price: prices.min, price_max: prices.max, status: status, status_label: STATUS_LABELS.fetch(status, status),
        campaign: lead[:campaign], skus: variations.flat_map { |v| v[:skus] }.uniq,
        metrics: metrics, flag: item_flag(metrics, campaign), variations_count: variations.size, variations: variations
      }
    end

    STATUS_LABELS = { "active" => "Ativo", "paused" => "Pausado" }.freeze

    def item_payload(item, raw, campaigns, real_units: 0, skus: [])
      metrics = derive(
        clicks: raw["clicks"].to_i, prints: raw["prints"].to_i, cost: raw["cost"].to_f, total_amount: raw["total_amount"].to_f,
        direct_amount: raw["direct_amount"].to_f, indirect_amount: raw["indirect_amount"].to_f, units: raw["units_quantity"].to_i,
        direct_units: raw["direct_units_quantity"].to_i, indirect_units: raw["indirect_units_quantity"].to_i,
        organic_units: raw["organic_units_quantity"].to_i, organic_amount: raw["organic_units_amount"].to_f
      )
      metrics = metrics.merge(real_units: real_units, cost_per_real_sale: real_units.positive? ? (metrics[:cost] / real_units).round(2) : nil)
      campaign = campaigns[item.campaign_id]
      {
        item_id: item.item_id, title: item.title, thumbnail: item.thumbnail, permalink: item.permalink, price: item.price&.to_f,
        status: item.status, status_label: STATUS_LABELS.fetch(item.status, item.status), family_id: item.family_id, skus: skus,
        campaign: { id: item.campaign_id, name: campaign&.name || "Campanha encerrada", status: campaign&.status,
                    status_label: campaign_status_label(campaign) },
        listing_type: item.listing_type_id, logistic_type: item.logistic_type, catalog: item.catalog_listing,
        buy_box_winner: item.buy_box_winner, recommended: item.recommended, has_discount: item.has_discount,
        metrics: metrics, flag: item_flag(metrics, campaign)
      }
    end

    # Sinais para a tela: gastou e não vendeu, ACOS acima da meta da campanha, ou performando bem.
    def item_flag(metrics, campaign)
      cost = metrics[:cost]
      return nil if cost < MIN_COST_TO_FLAG && metrics[:units].zero?
      return { key: "sem_venda", label: "Gastou e não vendeu", tone: "bad" } if cost >= MIN_COST_TO_FLAG && metrics[:units].zero?

      target = campaign&.acos_target&.to_f
      return nil if target.nil? || target.zero? || metrics[:acos].nil?
      return { key: "acos_alto", label: "ACOS acima da meta", tone: "warn" } if metrics[:acos] > target * 1.2

      { key: "bom", label: "Dentro da meta", tone: "ok" } if metrics[:acos] <= target
    end

    # Busca por pai (27/12/2026): MLB, SKU ou título de uma variação encontra o pai e marca as variações encontradas
    # (`matched_item_ids`, a tela já abre o pai nelas); nome ou código da família encontra o pai inteiro.
    def apply_search(rows)
      q = @params[:q].to_s.strip.downcase
      return rows if q.empty?

      rows.filter_map do |row|
        if row[:group]
          hits = row[:variations].select { |v| item_matches?(v, q) }
          family_hit = row[:title].to_s.downcase.include?(q) || row[:family_id].to_s.include?(q)
          next nil if hits.empty? && !family_hit

          ids = hits.map { |v| v[:item_id] }
          row.merge(matched_item_ids: ids, variations: row[:variations].sort_by { |v| ids.include?(v[:item_id]) ? 0 : 1 })
        elsif item_matches?(row, q)
          row
        end
      end
    end

    def item_matches?(item, q)
      item[:item_id].to_s.downcase.include?(q) || item[:title].to_s.downcase.include?(q) ||
        Array(item[:skus]).any? { |sku| sku.to_s.downcase.include?(q) }
    end

    def item_sort = ITEM_SORTS.include?(@params[:sort].to_s) ? @params[:sort].to_s : "cost"
    def item_dir = @params[:dir].to_s == "asc" ? "asc" : "desc"

    def sort_items(rows)
      key = item_sort
      return sort_by_campaign(rows) if key == "campaign"

      rows.sort_by do |r|
        value = case key
        when "title" then r[:title].to_s.downcase
        when "price" then r[:price]
        else r[:metrics][key.to_sym]
        end
        nil_last = value.nil? ? 1 : 0
        if value.is_a?(String)
          # strings: ordem alfabética; descendente por inversão de bytes
          [ nil_last, item_dir == "asc" ? value : value.unpack("C*").map { |b| -b } ]
        else
          [ nil_last, item_dir == "asc" ? (value || 0) : -(value || 0) ]
        end
      end
    end

    # Por campanha: nome em ordem alfabética (Z-A no descendente) e, dentro da campanha, maior investimento primeiro.
    def sort_by_campaign(rows)
      groups = rows.group_by { |r| r[:campaign][:name].to_s.downcase }
      names = groups.keys.sort
      names.reverse! if item_dir == "desc"
      names.flat_map { |name| groups[name].sort_by { |r| [ -r[:metrics][:cost].to_f, r[:key].to_s ] } }
    end

    def paging
      per = @params[:per_page].to_i
      per = 50 unless PER_PAGES.include?(per)
      [ [ @params[:page].to_i, 1 ].max, per ]
    end

    def sync_info
      { last_sync_at: @account.ads_synced_at, recent_sync_at: @account.ads_recent_synced_at, campaigns: @account.ml_ad_campaigns.count, ads: @account.ml_ad_items.count }
    end
  end
end
