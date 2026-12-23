# Seção Promoções: anúncios ativos com a promoção atual, a melhor oferta disponível (maior margem dentro da faixa
# mínima–máxima, pós Ads) e o ganho da troca; promoções da Central do ML; detalhe de um anúncio com todas as ofertas;
# exportação em CSV. Margem mínima: a do anúncio (ml_promotion_settings) ou a geral da empresa (min_margin_pct).
require "csv" # stdlib; vira gem no Ruby 3.4

module Painel
  class PromotionsQuery
    PER_PAGES = [ 25, 50, 100 ].freeze
    SORTS = %w[gain margin best_margin title price review_round].freeze
    STATUSES = {
      "trocar" => [ "Trocar por melhor", "warn" ], "acima_maxima" => [ "Acima da máxima", "warn" ],
      # a melhor oferta (mais perto do alvo na mínima) reduz o lucro por unidade, dentro da tolerância de redução
      # configurada: antes de 27/11/2026 aparecia como "Trocar por melhor" com ganho negativo (pedido do usuário)
      "baixar_alvo" => [ "Baixar preço até o alvo", "neutral" ],
      "sem_promocao" => [ "Sem promoção", "warn" ],
      "ok" => [ "Na melhor", "ok" ], "abaixo_minima" => [ "Abaixo da mínima", "bad" ],
      "sem_custo" => [ "Sem custo", "neutral" ], "para_revisar" => [ "Para revisar", "bad" ],
      # nenhuma oferta cabe hoje, mas a automação já programou a troca para quando a promoção atual acabar: não precisa de
      # revisão (pedido do usuário em 15/11/2026)
      "programado" => [ "Programado", "ok" ],
      # nem o preço cheio atinge a margem mínima: a automação deixa na oferta mais perto da mínima (15/11/2026)
      "minima_inalcancavel" => [ "Mínima inalcançável", "warn" ],
      # regra nova (09/12/2026): nenhuma oferta cabe, mas o preço cheio cabe nos limites; nada a fazer: sem promoção já está
      # certo, e com promoção atual o anúncio volta ao preço cheio quando ela acabar (só troca antes se baixar o preço)
      "preco_cheio" => [ "Fica no preço cheio", "ok" ]
    }.freeze
    GAIN_EPSILON = 0.01

    def self.call(account, params) = new(account, params).call
    def self.detail(account, item_id) = new(account, {}).detail(item_id)
    def self.export_csv(account) = new(account, {}).export_csv
    def self.evaluate_item(account, item_id) = new(account, {}).evaluate_item(item_id)
    def self.evaluate_all(account) = new(account, {}).evaluate_all
    def self.actions(account, params) = new(account, params).actions

    KIND_LABELS = { "aderir" => "Entrou", "ajustar_preco" => "Ajustou o preço", "trocar" => "Trocou", "sair" => "Saiu",
                    "agendar" => "Entrou na próxima (começa depois)", "reverter" => "Voltou ao preço anterior" }.freeze
    # Troca ou ajuste que reduziu o lucro por unidade (baixou o preço até o alvo, dentro da tolerância): nome próprio no Histórico.
    LOWER_LABEL = "Baixou o preço até o alvo".freeze

    def self.kind_label(kind, gain)
      return LOWER_LABEL if %w[trocar ajustar_preco aderir].include?(kind) && gain && gain.to_f < -GAIN_EPSILON

      KIND_LABELS.fetch(kind, kind)
    end
    SOURCE_LABELS = { "tela" => "Pela tela", "lote" => "Em lote", "rotina" => "Rotina das 03:00", "simulacao" => "Simulação",
                      "catalogo" => "Catálogo (volta ao preço)" }.freeze

    def initialize(account, params)
      @account = account
      @company = account.settings_company
      @params = params
    end

    # A lista agrupa as variações de um produto (SKUs com o mesmo produto pai no Olist) numa linha só, com os anúncios
    # dentro; anúncio sem pai fica numa linha própria. Contagens, resumo e filtros são por anúncio; a paginação, por linha.
    def call
      rows = build_rows(items_scope.to_a)
      expire_review_dismissals!(rows)
      attach_review_rounds!(rows)
      attach_needs!(rows)
      attach_no_promo_reasons!(rows)
      # "Para revisar" não conta os anúncios marcados para não automatizar (quem não automatiza não precisa revisar) nem
      # os marcados "Ciente, nada a ser feito"
      counts = STATUSES.keys.index_with { |k| rows.count { |r| r[:status][:key] == k && !(k == "para_revisar" && review_hidden?(r)) } }
      counts["nao_automatizados"] = rows.count { |r| r[:manual] }
      counts["revisar_ciente"] = rows.count { |r| dismissed_view?(r) }
      # "Precisa de você" (aba Resumo, contador da guia, filtro e selos): uma fonte só, `row[:needs]` (09/12/2026)
      counts["precisa_voce"] = rows.count { |r| r[:needs].any? }
      NEEDS.each { |k| counts["precisa_#{k}"] = rows.count { |r| r[:needs].include?(k) } }
      counts["catalogo"] = rows.count { |r| r[:catalog] }
      counts["sem_promo"] = rows.count { |r| no_promo_view?(r) }
      counts["catalogo_perdendo"] = rows.count { |r| r.dig(:catalog_info, :state) == "perdendo" }
      top = group_rows(rows)
      filtered = filter(top)
      sorted = sort(filtered)
      page, per = paging

      {
        summary: summary(rows), counts: counts,
        items: sorted.slice((page - 1) * per, per) || [],
        total: sorted.size, page: page, per_page: per, sort: sort_key, dir: sort_dir,
        promotions: promotions,
        rules: { min_margin_pct: @company.min_margin_pct.to_f, max_margin_pct: @company.max_margin_pct&.to_f },
        automation: { allow_margin_drop: @company.promo_allow_margin_drop, margin_drop_tolerance: @company.promo_margin_drop_tolerance&.to_f,
                      include_catalog: @company.promo_include_catalog, routine_enabled: @company.promo_routine_enabled,
                      routine_mode: @company.promo_routine_mode, schedule_hour: @company.promo_schedule_hour,
                      schedule_days: @company.promo_schedule_days, margin_basis: @company.promo_margin_basis,
                      price_target: @company.promo_price_target, allow_price_increase: @company.promo_allow_price_increase,
                      allow_lightning: @company.promo_allow_lightning, engine: PromotionEngine.for(@company),
                      limits_follow_product: @company.promo_limits_follow_product, renew_own_discount: @company.promo_renew_own_discount,
                      max_discount_pct: @company.promo_max_discount_pct&.to_f },
        catalog_alerts: catalog_alerts,
        synced_at: @account.promotions_synced_at
      }
    end

    # Anúncios de catálogo que seguiram sem ganhar depois de voltar ao preço anterior: análise manual.
    def catalog_alerts
      checks = @account.ml_catalog_checks.where(status: "analise_manual").order(checked_at: :desc).limit(50)
      titles = @account.ml_items.where(item_id: checks.map(&:item_id)).pluck(:item_id, :title).to_h
      checks.map { |c| { id: c.id, item_id: c.item_id, title: titles[c.item_id], ml_status: c.ml_status, message: c.message, checked_at: c.checked_at } }
    end

    def detail(item_id)
      item = @account.ml_items.find(item_id)
      row, evaluated = build_row(item, offers_by_item([ item.item_id ])[item.item_id] || [], context([ item ]), with_offers: true)
      row.merge(offers: evaluated.sort_by { |e| [ e[:valid] ? 0 : 1, -(e[:margin_pct] || -999) ] }.map { |e| offer_payload(e) },
                sku_items: sku_siblings(item),
                variation_total: (variation_ids = PromotionSettings.variation_item_ids(@account, item)).size,
                variation_sku_total: @account.ml_items.where(item_id: variation_ids).distinct.count(:sku),
                variation_items: PromotionSettings.counterpart_item_ids(@account, item).then do |ids|
                  @account.ml_items.where(item_id: ids).pluck(:item_id, :title, :sku).map { |id, title, sku| { item_id: id, title: title, sku: sku } }
                end)
    end

    # => { item:, row:, current:, best:, evaluated: } de um anúncio (usado para aplicar a melhor oferta).
    def evaluate_item(item_id)
      item = @account.ml_items.find(item_id)
      row, evaluated = build_row(item, offers_by_item([ item.item_id ])[item.item_id] || [], context([ item ]))
      { item: item, row: row, evaluated: evaluated, current: @last_current, best: @last_best, evaluator: @last_evaluator, drop_key: @last_drop_key }
    end

    # => [ { item:, row:, current:, best: } ] de todos os anúncios ativos (usado pela rotina das 03:00).
    def evaluate_all
      items = items_scope.to_a
      ctx = context(items)
      items.map do |item|
        row, evaluated = build_row(item, ctx[:offers][item.item_id] || [], ctx)
        { item: item, row: row, current: @last_current, best: @last_best, setting: ctx[:settings][item.item_id],
          evaluated: evaluated, evaluator: @last_evaluator, catalog_entry: @last_catalog_entry, drop_key: @last_drop_key }
      rescue StandardError => e
        # um anúncio com dado inesperado não pode derrubar a rotina inteira (05/11/2026): fica de fora, com o motivo
        Rails.logger.error("PromotionsQuery.evaluate_all #{item.item_id}: #{e.class}: #{e.message}")
        { item: item, error: "#{e.class}: #{e.message}".truncate(200) }
      end
    end

    # Histórico das ações nas promoções, as mais novas primeiro (filtro opcional por anúncio).
    def actions
      scope = @account.ml_promotion_actions.order(created_at: :desc).limit(200)
      scope = scope.where(item_id: @params[:item_id]) if @params[:item_id].present?
      titles = @account.ml_items.where(item_id: scope.map(&:item_id).uniq).pluck(:item_id, :title).to_h
      users = User.where(id: scope.map(&:user_id).compact.uniq).pluck(:id, :name).to_h
      scope.map do |a|
        { id: a.id, item_id: a.item_id, title: titles[a.item_id], kind: a.kind, kind_label: self.class.kind_label(a.kind, a.gain),
          source: a.source, source_label: SOURCE_LABELS.fetch(a.source, a.source), ok: a.ok, error: a.error, forced_reason: a.forced_reason,
          from: a.from_type && { name: a.from_name, price: a.from_price&.to_f, margin_pct: a.from_margin_pct&.to_f },
          to: a.to_type && { name: a.to_name, price: a.to_price&.to_f, margin_pct: a.to_margin_pct&.to_f },
          gain: a.gain&.to_f, user: users[a.user_id], created_at: a.created_at }
      end
    end

    def export_csv
      items = items_scope.to_a
      by_item = offers_by_item(items.map(&:item_id))
      ctx = context(items)
      promos = @account.ml_promotions.index_by(&:promotion_id)

      CSV.generate(col_sep: ";") do |csv|
        csv << [ "Promoção", "ID da promoção", "Tipo", "Situação da promoção", "Início", "Fim", "Anúncio", "Título", "SKU",
                 "Situação no anúncio", "Preço original", "Preço da oferta", "Preço mínimo", "Preço máximo", "Parte do ML (%)",
                 "Parte do vendedor (%)", "Margem (%)", "Lucro por unidade (R$)", "Observação" ]
        items.each do |item|
          evaluator = evaluator_for(item, ctx)
          (by_item[item.item_id] || []).each do |offer|
            e = evaluator.evaluate_offer(offer)
            promo = promos[offer.promotion_id]
            csv << [ offer.name || promo&.name || e[:label], offer.promotion_id, e[:label], promo&.status, date(offer.start_date),
                     date(offer.finish_date), item.item_id, item.title, item.sku, offer.status, num(offer.original_price),
                     num(e[:price] || offer.price), num(offer.min_price), num(offer.max_price), num(offer.meli_percentage),
                     num(offer.seller_percentage), num(e[:margin_pct]), num(e[:profit]), e[:reason] ]
          end
        end
      end
    end

    private

    def items_scope
      @account.ml_items.where(status: "active")
        .select(:item_id, :title, :sku, :thumbnail, :permalink, :price, :original_price, :listing_type_id, :logistic_type,
                :available_quantity, :ship_cost, :fee_now, :fee_details, :category_id, :catalog_listing, :item_relations, :sold_quantity,
                :catalog_status, :catalog_price_to_win, :catalog_winner_price, :catalog_checked_at)
    end

    def offers_by_item(item_ids)
      @account.ml_promotion_offers.where(item_id: item_ids).to_a.group_by(&:item_id)
    end

    def context(items)
      skus = items.map(&:sku).compact_blank.uniq
      olist = Olist::UnitCost.for_skus(@company, skus, account: @account)
      manual = @company.ml_costs.where(sku: skus).index_by(&:sku)
      missing = items.reject { |i| olist[i.sku] || manual[i.sku] }.map(&:item_id)
      {
        olist: olist,
        manual: manual,
        by_variation: VariationCost.for_items(@account, missing),
        settings: @account.ml_promotion_settings.where(item_id: items.map(&:item_id)).index_by(&:item_id),
        drop_refs: @account.ml_promotion_drop_refs.where(item_id: items.map(&:item_id)).index_by(&:item_id),
        ads: ads_per_unit(items.map(&:item_id)),
        offers: offers_by_item(items.map(&:item_id)),
        sales: ItemMetric.where(item_id: items.map(&:item_id)).pluck(:item_id, :units_30d).to_h,
        synced_with_catalog: synced_with_catalog,
        scheduled: scheduled_by_item(items.map(&:item_id))
      }
    end

    # Troca já programada pela automação (ação "agendar" que deu certo e ainda não chegou a hora), a mais recente por anúncio.
    def scheduled_by_item(ids)
      @account.ml_promotion_actions.pending_schedules.where(item_id: ids)
              .order(:created_at).each_with_object({}) do |a, h|
        h[a.item_id] = { effective_at: a.effective_at, name: a.to_name, type: a.to_type, price: a.to_price&.to_f,
                         margin_pct: a.to_margin_pct&.to_f, label: PromotionEvaluator::TYPE_LABELS.fetch(a.to_type, a.to_type) }
      end
    end

    CATALOG_STATES = { "winning" => "ganhando", "sharing_first_place" => "compartilhando", "competing" => "perdendo",
                       "listed" => "perdendo" }.freeze

    # Anúncio de catálogo: ganhando ou perdendo a vitrine (lido do ML a cada 30 minutos) e, perdendo, o preço para
    # ganhar e a oferta que chega nele (a que dá mais lucro, de preferência dentro das regras).
    def catalog_info(item, current, evaluated, evaluator)
      @last_catalog_entry = nil
      return nil unless item.catalog_listing

      state = CATALOG_STATES[item.catalog_status] || "sem_dados"
      today = (current&.dig(:price) || item.price).to_f
      info = { state: state, ml_status: item.catalog_status, checked_at: item.catalog_checked_at, price_today: today,
               price_to_win: item.catalog_price_to_win&.to_f, winner_price: item.catalog_winner_price&.to_f }
      return info unless state == "perdendo" && info[:price_to_win]

      target = info[:price_to_win]
      info[:reduce_by] = (today - target).round(2)
      info[:reduce_pct] = today.positive? ? ((today - target) / today * 100).round(1) : nil
      entry = catalog_entry(evaluated, evaluator, target)
      @last_catalog_entry = entry
      info[:suggestion] = entry && short(entry)
      info[:message] = if entry.nil? then "nenhuma oferta chega a #{brl(target)}"
      elsif entry[:valid] then "#{entry[:label]} a #{brl(entry[:price])} cabe nas regras"
      else "#{entry[:label]} a #{brl(entry[:price])} chega ao preço, mas fica #{entry[:reason]}"
      end
      info
    end

    # A oferta que chega ao preço para ganhar: as de faixa no próprio preço alvo (se o ML aceitar), as de preço fixo se
    # já estiverem abaixo dele. Prefere a que cabe nas regras e, entre elas, a de maior lucro.
    def catalog_entry(evaluated, evaluator, target)
      seen = {}
      options = evaluated.filter_map do |e|
        o = e[:offer]
        next unless PromotionEvaluator::PRICE_TYPES.include?(o.promotion_type) && o.status != "pending"
        next if seen[[ o.promotion_id, o.promotion_type ]]

        seen[[ o.promotion_id, o.promotion_type ]] = true
        if o.flexible? && target >= o.min_price.to_f - 0.005 && target <= o.max_price.to_f + 0.005
          evaluator.evaluate_offer(o, price: target)
        elsif !o.flexible? && e[:price] && e[:price] <= target + 0.005
          e
        end
      end
      options.select { |e| e[:profit] }.max_by { |e| [ e[:valid] ? 1 : 0, e[:profit] ] }
    end

    def brl(v) = ActiveSupport::NumberHelper.number_to_currency(v, unit: "R$", separator: ",", delimiter: ".")

    # Anúncios tradicionais ligados a um anúncio de catálogo (item_relations de qualquer um dos dois lados).
    # Mesma regra da aba Anúncios › Tradicional (Painel::CatalogSync).
    def synced_with_catalog
      @synced_with_catalog ||= Painel::CatalogSync.for(@account).map.keys.to_set
    end

    # Custo de Ads por unidade de cada anúncio nos últimos 15 dias fechados: gasto ÷ unidades vendidas (vendas não
    # canceladas). Sem gasto, ou gasto sem nenhuma venda, fica zero (o gasto sem venda aparece à parte).
    def ads_per_unit(item_ids) = AdsUnitCost.for_items(@account, item_ids)

    def build_rows(items)
      ctx = context(items)
      items.map { |item| build_row(item, ctx[:offers][item.item_id] || [], ctx).first }
    end

    # Limite temporário do anúncio (com data): vale até temp_until (inclusive, horário de Brasília); depois, os de sempre.
    def self.temp_limit_active?(setting, today = Time.current.in_time_zone("America/Sao_Paulo").to_date)
      setting&.temp_until.present? && setting.temp_until >= today && setting.temp_limit_mode.present?
    end

    def evaluator_for(item, ctx)
      setting = ctx[:settings][item.item_id]
      ads = ctx[:ads][item.item_id]&.dig(:unit).to_f
      limits = if self.class.temp_limit_active?(setting)
        if setting.temp_limit_mode == "price"
          { min_pct: nil, max_pct: nil, min_price: setting.temp_min_price&.to_f, max_price: setting.temp_max_price&.to_f }
        else
          { min_pct: (setting.temp_min_margin_pct || @company.min_margin_pct)&.to_f, max_pct: (setting.temp_max_margin_pct || @company.max_margin_pct)&.to_f }
        end
      elsif setting&.limit_mode == "price"
        { min_pct: nil, max_pct: nil, min_price: setting.min_price&.to_f, max_price: setting.max_price&.to_f }
      else
        { min_pct: (setting&.min_margin_pct || @company.min_margin_pct)&.to_f, max_pct: (setting&.max_margin_pct || @company.max_margin_pct)&.to_f }
      end
      rules = PromotionEvaluator::Rules.new(**limits, tax_pct: @company.tax_pct.to_f, fixed_pct: @company.fixed_expenses_pct.to_f, ads_unit: ads,
                                            price_cap: price_cap(item, ctx), current_price: current_price(item, ctx),
                                            allow_margin_drop: @company.promo_allow_margin_drop,
                                            margin_drop_tol: @company.promo_margin_drop_tolerance&.to_f,
                                            basis: @company.promo_margin_basis, target: @company.promo_price_target,
                                            allow_increase: @company.promo_allow_price_increase, allow_lightning: @company.promo_allow_lightning,
                                            drop_ref_pct: @company.promo_allow_margin_drop ? PromotionDropRef.effective(ctx[:drop_refs]&.dig(item.item_id), drop_key(item, ctx)) : nil,
                                            engine: PromotionEngine.for(@company), max_discount_pct: @company.promo_max_discount_pct&.to_f)
      PromotionEvaluator.new(item: item, cost: unit_cost(item, ctx), rules: rules)
    end

    # Chave das configurações que renovam a referência da redução de margem (ver PromotionDropRef).
    def drop_key(item, ctx)
      PromotionDropRef.key_for(@company, ctx[:settings][item.item_id], unit_cost(item, ctx))
    end

    # Preço cheio do anúncio (o Lunna nunca altera): nenhuma oferta pode passar dele. O preço final da promoção pode
    # subir ou descer em relação ao de hoje, desde que fique abaixo do preço cheio e dentro dos limites.
    def price_cap(item, _ctx)
      (item.original_price || item.price)&.to_f
    end

    # Preço da última promoção (o que o comprador paga hoje): base do limite de aumento. Sem promoção, o preço do anúncio.
    def current_price(item, ctx)
      active = (ctx[:offers]&.dig(item.item_id) || [])
        .select { |o| o.status == "started" && o.price.to_f.positive? && PromotionEvaluator::PRICE_TYPES.include?(o.promotion_type) }
      active.map { |o| o.price.to_f }.min || item.price&.to_f
    end

    def unit_cost(item, ctx)
      olist = ctx[:olist][item.sku]
      return olist.value.to_f if olist

      manual = ctx[:manual][item.sku]
      return manual.cost.to_f + manual.extra.to_f if manual

      ctx[:by_variation][item.item_id]&.value&.to_f
    end

    # O desconto próprio (PRICE_DISCOUNT) sempre pode ser criado: quando o ML não listou a oferta, entra uma candidata
    # com a faixa usual do ML (20% a 95% do preço cheio), para a escolha e para a "oferta cabível".
    def with_own_discount(item, offers)
      return offers if offers.any? { |o| o.promotion_type == "PRICE_DISCOUNT" }

      full = (item.original_price || item.price).to_f
      return offers unless full.positive?

      offers + [ MlPromotionOffer.new(ml_account: @account, item_id: item.item_id, promotion_type: "PRICE_DISCOUNT", status: "candidate",
                                      original_price: full, min_price: (full * 0.2).round(2), max_price: (full * 0.95).round(2),
                                      fees: item.fee_details.presence) ]
    end

    def build_row(item, offers, ctx, with_offers: false)
      evaluator = evaluator_for(item, ctx)
      offers = with_own_discount(item, offers)
      evaluated = evaluator.evaluate(offers)
      current = evaluator.current
      best = evaluator.best(evaluated)
      @last_current = current
      @last_best = best
      @last_evaluator = evaluator
      @last_drop_key = drop_key(item, ctx)
      full_price = (item.original_price || item.price).to_f
      setting = ctx[:settings][item.item_id]
      cost = unit_cost(item, ctx)

      row = {
        item_id: item.item_id, title: item.title, sku: item.sku, thumbnail: item.thumbnail, permalink: item.permalink,
        listing_type: item.listing_type_id, logistic_type: item.logistic_type, stock: item.available_quantity,
        # catálogo: anúncio de catálogo (com ou sem sincronização com um tradicional) ou tradicional sincronizado
        catalog: item.catalog_listing ? (item.item_relations.present? ? "sincronizado" : "sem_sincronizacao") : nil,
        synced_with_catalog: !item.catalog_listing && ctx[:synced_with_catalog].include?(item.item_id),
        sold_total: item.sold_quantity, sold_30d: ctx[:sales][item.item_id] || 0,
        catalog_info: catalog_info(item, current, evaluated, evaluator),
        full_price: full_price, cost: cost,
        base: evaluator.base(full_price)&.slice(:price, :profit, :margin_pct, :profit_before_ads, :margin_before_ads_pct, :costs),
        ads: ctx[:ads][item.item_id] || { spend: 0.0, units: 0, unit: 0.0, days: @company.ads_cost_days },
        current: current && short(current), best: best && short(best),
        gain: gain(current, best),
        # referência da redução de margem: "referência X% em dd/mm" e quanto da tolerância já foi usado (27/11/2026)
        drop_ref: PromotionDropRef.info(ctx[:drop_refs]&.dig(item.item_id), drop_key(item, ctx), evaluator),
        offers_count: evaluated.count { |e| e[:valid] },
        settings: {
          limit_mode: setting&.limit_mode || "margin",
          min_margin_pct: setting&.min_margin_pct&.to_f, max_margin_pct: setting&.max_margin_pct&.to_f,
          min_price: setting&.min_price&.to_f, max_price: setting&.max_price&.to_f,
          apply_to_sku: setting&.apply_to_sku || false, apply_to_variations: setting&.apply_to_variations || false,
          rules_note: setting&.rules_note,
          temp_limit: setting&.temp_until && {
            mode: setting.temp_limit_mode, min_margin_pct: setting.temp_min_margin_pct&.to_f, max_margin_pct: setting.temp_max_margin_pct&.to_f,
            min_price: setting.temp_min_price&.to_f, max_price: setting.temp_max_price&.to_f, until: setting.temp_until,
            active: self.class.temp_limit_active?(setting)
          },
          automation_enabled: setting.nil? || setting.automation_enabled,
          effective_min_pct: (setting&.min_margin_pct || @company.min_margin_pct).to_f,
          effective_max_pct: (setting&.max_margin_pct || @company.max_margin_pct)&.to_f
        },
        status: status_label(status_key(cost, current, best, evaluator, ctx[:scheduled]&.dig(item.item_id))),
        scheduled: ctx[:scheduled]&.dig(item.item_id),
        unreachable: unreachable_info(cost, current, best, evaluated, evaluator),
        review: review_for(cost, current, best, evaluated, evaluator),
        # guia "Sem promoção" (16/12/2026): por que está sem e a oferta que dá para aplicar mesmo assim
        no_promo: current.nil? ? no_promo_offers(cost, best, evaluated, evaluator) : nil,
        notes: setting&.rules_note.presence,
        # "não automatizar promoções neste anúncio": a rotina e o lote não mexem; a melhor oferta segue sugerida
        manual: setting.present? && !setting.automation_enabled,
        # "Ciente, nada a ser feito" (18/11/2026): fora de "Precisa de você" enquanto o anúncio seguir na mesma promoção
        # (09/12/2026; marcas antigas, sem promoção guardada, valem enquanto seguir em revisão)
        promo_key: self.class.promo_key(current),
        review_dismissed: setting&.review_dismissed_at.present? &&
          (setting.review_dismissed_promo.nil? || setting.review_dismissed_promo == self.class.promo_key(current)) || false
      }
      [ row, evaluated ]
    end

    def status_key(cost, current, best, evaluator, scheduled = nil)
      return "sem_custo" if cost.nil?
      if needs_review?(current, best, evaluator)
        return "programado" if scheduled
        return "minima_inalcancavel" if evaluator.min_unreachable?
        return "preco_cheio" if evaluator.nova? && evaluator.full_price_fits?

        return "para_revisar"
      end
      return "sem_promocao" if current.nil?
      return "acima_maxima" if current[:reason] == "acima da margem máxima"
      return "abaixo_minima" unless current[:valid]
      return gain(current, best).to_f > GAIN_EPSILON ? "trocar" : "baixar_alvo" if changes?(current, best)

      "ok"
    end

    # Nenhuma oferta cabe nas regras e a situação de hoje também não (promoção atual fora dos limites, ou sem promoção
    # com o preço do anúncio fora deles): nada é aplicado, vai para revisão.
    def needs_review?(current, best, evaluator)
      return false unless best.nil?
      return !current[:valid] if current

      !evaluator.baseline_valid?
    end

    # Mínima inalcançável: a margem do preço cheio e a oferta mais perto da mínima (a que a automação usa).
    def unreachable_info(cost, current, best, evaluated, evaluator)
      return nil unless cost && needs_review?(current, best, evaluator) && evaluator.min_unreachable?

      closest = evaluator.closest_to_min(evaluated.map { |e| e[:offer] })
      { min_pct: evaluator.rules.min_pct, full_price_margin: evaluator.full_price_margin,
        closest: closest && short(closest), loss: closest.nil? || evaluator.rule_margin(closest).to_f <= 0 }
    end

    # A melhor oferta muda algo (outra promoção ou outro preço) em relação à atual.
    def changes?(current, best)
      return false if best.nil? || best.equal?(current) || best[:as_is]

      best[:offer].promotion_id != current[:offer].promotion_id || best[:offer].promotion_type != current[:offer].promotion_type ||
        (best[:price].to_f - current[:price].to_f).abs > GAIN_EPSILON
    end

    # Por que nada foi aplicado: a regra que barrou a promoção atual e as que barraram cada oferta (as mais comuns).
    # Por que nada foi aplicado: a regra que barrou a promoção atual, as que barraram cada oferta (as mais comuns), a
    # melhor oferta barrada (a de maior margem entre as que não cabem, com o que faltou) e o que mudar para caber.
    def review_for(cost, current, best, evaluated, evaluator)
      return nil unless cost && needs_review?(current, best, evaluator)

      offers = evaluated.reject { |e| e[:as_is] }.select { |e| e[:reason].present? && PromotionEvaluator::PRICE_TYPES.include?(e[:offer].promotion_type) }
      tally = offers.group_by { |e| e[:reason] }.transform_values(&:size).sort_by { |_, n| -n }
      # melhor barrada: só as que a automação escolheria (sem campanha do vendedor). Desde 04/11/2026 não precisa render
      # mais que hoje (pedido do usuário: com o alvo na margem mínima, a oferta mais barata barrada pela trava de lucro
      # também deve aparecer). Oferta no mesmo preço da atual não é sugerida (trocar não muda nada).
      blocked = offers.select { |e| e[:margin_pct] && e[:offer].promotion_type != "SELLER_CAMPAIGN" }
        .reject { |e| current && (e[:price].to_f - current[:price].to_f).abs < 0.005 && e[:offer].promotion_type == current[:offer].promotion_type }
        .max_by { |e| [ e[:margin_pct], e[:offer].finish_date.to_i ] }
      # a oferta que cabe nos limites (outra campanha, ou o desconto próprio), mesmo que fira a trava de lucro ou a regra
      # de aumento: a tela mostra ao lado da barrada e deixa aplicar
      fit = evaluator.fitting(evaluated.map { |e| e[:offer] }.uniq)
      {
        fitting: fit && short(fit).merge(soft_reason: fit[:soft_reason]),
        current_reason: current && current[:reason],
        reasons: tally.first(3).map { |reason, n| { reason: reason, offers: n } },
        label: current&.dig(:reason) || tally.first&.first || "nenhuma oferta disponível",
        blocked_best: blocked && short(blocked).merge(shortfall: shortfall(blocked, evaluator.rules)),
        suggestion: blocked && suggestion(blocked, evaluator.rules),
        suggested: blocked && suggested_limit(blocked)
      }
    end

    # Campo e valor que, preenchidos nos limites do anúncio, fariam a melhor barrada caber (botão "Usar a sugestão").
    def suggested_limit(e)
      case e[:reason]
      when "abaixo da margem mínima" then e[:margin_pct].positive? ? { field: "min_margin_pct", value: e[:margin_pct].floor(1) } : nil
      when "acima da margem máxima" then { field: "max_margin_pct", value: e[:margin_pct].ceil(1) }
      when "abaixo do valor mínimo" then { field: "min_price", value: e[:price] }
      when "acima do valor máximo" then { field: "max_price", value: e[:price] }
      end
    end

    # O que faltou para a oferta barrada caber na regra que a barrou.
    def shortfall(e, rules)
      case e[:reason]
      when "abaixo da margem mínima" then format("margem %.1f%%, mínima %.1f%%: faltam %.1f p.p.", e[:margin_pct], rules.min_pct, rules.min_pct - e[:margin_pct])
      when "acima da margem máxima" then format("margem %.1f%%, máxima %.1f%%: %.1f p.p. acima", e[:margin_pct], rules.max_pct, e[:margin_pct] - rules.max_pct)
      when "abaixo do valor mínimo" then format("preço R$ %.2f, mínimo R$ %.2f", e[:price], rules.min_price)
      when "acima do valor máximo" then format("preço R$ %.2f, máximo R$ %.2f", e[:price], rules.max_price)
      else e[:reason]
      end
    end

    # Mudança nos limites do anúncio que faria a melhor oferta barrada caber.
    def suggestion(e, rules)
      case e[:reason]
      when "abaixo da margem mínima"
        if e[:margin_pct] <= 0 then "nenhuma oferta dá lucro: rever o custo do produto ou o preço cheio do anúncio"
        else format("baixar a margem mínima deste anúncio para %.1f%% (ou reduzir o custo)", e[:margin_pct].floor(1))
        end
      when "acima da margem máxima" then format("subir a margem máxima deste anúncio para %.1f%%", e[:margin_pct].ceil(1))
      when "abaixo do valor mínimo" then format("baixar o valor mínimo para R$ %.2f", e[:price])
      when "acima do valor máximo" then format("subir o valor máximo para R$ %.2f", e[:price])
      when /^aumentaria o preço/ then "esperar a promoção atual acabar, ou permitir o aumento do preço (Promoções, abaixo dos cards)"
      when /^oferta relâmpago não autorizada/ then "autorizar a adesão de Oferta Relâmpago (Promoções, abaixo dos cards)"
      when "acima do preço cheio do anúncio" then "nenhuma: o preço cheio é o teto"
      else nil
      end
    end

    def gain(current, best)
      return nil if best.nil? || current.nil? || best.equal?(current)

      (best[:profit] - current[:profit]).round(2)
    end

    def short(e)
      o = e[:offer]
      { promotion_id: o.promotion_id, type: o.promotion_type, label: e[:label], name: o.name, status: o.status,
        price: e[:price], margin_pct: e[:margin_pct], profit: e[:profit], meli_amount: e[:meli_amount],
        profit_before_ads: e[:profit_before_ads], margin_before_ads_pct: e[:margin_before_ads_pct],
        valid: e[:valid], reason: e[:reason], start_date: o.start_date || promo_dates(o)&.first, finish_date: o.finish_date || promo_dates(o)&.last, costs: e[:costs],
        action: action_for(e) }
    end

    # O que aplicar esta oferta significa: manter, editar o preço da promoção atual ou entrar nela.
    def action_for(e)
      return "manter" if e[:as_is]
      return "editar_preco" if e[:offer].active?

      "aderir"
    end

    def offer_payload(e)
      o = e[:offer]
      short(e).merge(original_price: o.original_price&.to_f, min_price: o.min_price&.to_f, max_price: o.max_price&.to_f,
                     suggested_price: o.suggested_price&.to_f, meli_percentage: o.meli_percentage&.to_f,
                     seller_percentage: o.seller_percentage&.to_f, fixed_amount: o.fixed_amount&.to_f,
                     fee: e[:fee], flexible: o.flexible?, stock_reserved: o.stock_reserved)
    end

    # Validade da campanha quando a oferta do anúncio não traz datas (ex.: "Impulsione suas vendas").
    def promo_dates(offer)
      @promo_dates ||= @account.ml_promotions.pluck(:promotion_id, :start_date, :finish_date).to_h { |id, s, f| [ id, [ s, f ] ] }
      @promo_dates[offer.promotion_id]
    end

    def sku_siblings(item)
      return [] if item.sku.blank?

      @account.ml_items.where(sku: item.sku, status: %w[active paused]).where.not(item_id: item.item_id)
        .pluck(:item_id, :title, :listing_type_id).map { |id, title, type| { item_id: id, title: title, listing_type: type } }
    end

    def status_label(key)
      label, tone = STATUSES.fetch(key)
      { key: key, label: label, tone: tone }
    end

    def summary(rows)
      with_promo = rows.count { |r| r[:current] }
      {
        items: rows.size, with_promotion: with_promo, without_promotion: rows.size - with_promo,
        to_switch: rows.count { |r| r[:status][:key] == "trocar" },
        # só ganho de verdade (lucro por unidade que sobe); as reduções até o alvo têm contagem e valor à parte
        switch_gain: rows.sum { |r| r[:status][:key] == "trocar" && r[:gain].to_f.positive? ? r[:gain].to_f : 0.0 }.round(2),
        to_lower: rows.count { |r| r[:status][:key] == "baixar_alvo" },
        lower_loss: rows.sum { |r| r[:status][:key] == "baixar_alvo" ? r[:gain].to_f : 0.0 }.round(2),
        below_min: rows.count { |r| r[:status][:key] == "abaixo_minima" },
        to_review: rows.count { |r| r[:status][:key] == "para_revisar" && !review_hidden?(r) },
        scheduled: rows.count { |r| r[:status][:key] == "programado" },
        unreachable: rows.count { |r| r[:status][:key] == "minima_inalcancavel" },
        without_cost: rows.count { |r| r[:status][:key] == "sem_custo" },
        full_price: rows.count { |r| r[:status][:key] == "preco_cheio" },
        # o que só o usuário resolve (aba Resumo, 09/12/2026): custo, revisão de verdade, prejuízo em qualquer oferta e
        # regra escrita em texto (a rotina não lê; vira limite com data)
        # mesma fonte do filtro "Precisa de você" e dos selos (row[:needs]); total = anúncios distintos
        needs_you: {
          total: rows.count { |r| Array(r[:needs]).any? },
          review: rows.count { |r| Array(r[:needs]).include?("limites") },
          no_cost: rows.count { |r| Array(r[:needs]).include?("sem_custo") },
          loss: rows.count { |r| Array(r[:needs]).include?("prejuizo") },
          catalog: rows.count { |r| Array(r[:needs]).include?("catalogo") }
        }
      }
    end

    def promotions
      counts = @account.ml_promotion_offers.where.not(promotion_id: nil).group(:promotion_id, :status).count
      @account.ml_promotions.order(Arel.sql("finish_date ASC NULLS LAST")).map do |p|
        { promotion_id: p.promotion_id, type: p.promotion_type,
          label: PromotionEvaluator::TYPE_LABELS.fetch(p.promotion_type, p.promotion_type), name: p.name,
          status: p.status, start_date: p.start_date, finish_date: p.finish_date, deadline_date: p.deadline_date,
          active_items: counts.sum { |(id, st), n| id == p.promotion_id && %w[started pending].include?(st) ? n : 0 },
          candidate_items: counts.sum { |(id, st), n| id == p.promotion_id && st == "candidate" ? n : 0 } }
      end
    end

    # --- agrupamento por produto (variações) ---

    STATUS_PRIORITY = %w[para_revisar abaixo_minima minima_inalcancavel trocar acima_maxima sem_promocao baixar_alvo sem_custo programado preco_cheio ok].freeze

    def group_rows(rows)
      skus = rows.map { |r| r[:sku] }.compact_blank.uniq
      parent_of = OlistProduct.where(company_id: @company.id, sku: skus).where.not(parent_olist_id: nil).pluck(:sku, :parent_olist_id).to_h
      parents = OlistProduct.where(company_id: @company.id, olist_id: parent_of.values.uniq).index_by(&:olist_id)

      singles, grouped = rows.partition { |r| parent_of[r[:sku]].nil? }
      groups = grouped.group_by { |r| parent_of[r[:sku]] }.map do |parent_id, children|
        parent = parents[parent_id]
        children = children.sort_by { |c| [ c[:sku].to_s, c[:item_id] ] }
        statuses = children.map { |c| c[:status][:key] }
        worst = STATUS_PRIORITY.find { |k| statuses.include?(k) } || "ok"
        {
          group: true, key: "grp-#{parent_id}", parent_olist_id: parent_id,
          title: parent&.description.presence || children.first[:title], sku: parent&.sku, thumbnail: children.first[:thumbnail],
          item_id: children.first[:item_id], # anúncio que representa o grupo nos limites (aplicados a todas as variações)
          count: children.size, variations: children.map { |c| c[:sku] }.uniq.size,
          price_min: children.map { |c| c[:full_price] }.min, price_max: children.map { |c| c[:full_price] }.max,
          gain: children.filter_map { |c| c[:gain] }.max,
          current_margin: children.filter_map { |c| c.dig(:current, :margin_pct) }.min,
          best_margin: children.filter_map { |c| c.dig(:best, :margin_pct) }.max,
          status: status_label(worst), statuses: statuses.tally,
          children: children
        }
      end
      singles + groups
    end

    # --- filtros, ordenação e paginação ---

    # Filtra por anúncio: um grupo fica quando algum anúncio dele passa, e só com esses anúncios dentro.
    def filter(rows)
      need = @params[:status].to_s.start_with?("precisa_") ? @params[:status].to_s.delete_prefix("precisa_") : nil
      manual_only = @params[:status].to_s == "nao_automatizados"
      catalog_only = @params[:status].to_s == "catalogo"
      # "Ciente, nada a ser feito": a guia própria lista os dispensados de "Para revisar" (para desfazer)
      dismissed_only = @params[:status].to_s == "revisar_ciente"
      no_promo_only = @params[:status].to_s == "sem_promo"
      status = dismissed_only ? "para_revisar" : STATUSES.key?(@params[:status].to_s) ? @params[:status].to_s : nil
      promo_ids = @params[:promotion_id].present? ? @account.ml_promotion_offers.where(promotion_id: @params[:promotion_id]).pluck(:item_id).to_set : nil
      q = @params[:q].to_s.strip.downcase.presence
      keep = lambda do |r|
        (need.nil? || (need == "voce" ? Array(r[:needs]).any? : Array(r[:needs]).include?(need))) &&
        (!manual_only || r[:manual]) && (!catalog_only || r[:catalog]) && (!no_promo_only || no_promo_view?(r)) &&
          (dismissed_only ? dismissed_view?(r) :
            ((status.nil? || r[:status][:key] == status) && !(status == "para_revisar" && r[:manual]) &&
             (status != "para_revisar" || !r[:review_dismissed]))) &&
          (promo_ids.nil? || promo_ids.include?(r[:item_id])) &&
          (q.nil? || [ r[:item_id], r[:sku], r[:title] ].compact.any? { |v| v.downcase.include?(q) })
      end

      rows.filter_map do |r|
        next (keep.call(r) ? r : nil) unless r[:group]

        kids = r[:children].select { |c| keep.call(c) }
        kids = r[:children] if kids.empty? && q && [ r[:sku], r[:title] ].compact.any? { |v| v.downcase.include?(q) } && status.nil? && promo_ids.nil? && !manual_only && !catalog_only && !no_promo_only && need.nil?
        next nil if kids.empty?

        r.merge(children: kids, matched: kids.size)
      end
    end

    # Em "Para revisar" a ordem padrão é pela rodada em que o anúncio entrou, da mais recente para a mais antiga.
    def sort_key
      return @params[:sort].to_s if SORTS.include?(@params[:sort].to_s)

      %w[para_revisar revisar_ciente].include?(@params[:status].to_s) ? "review_round" : "gain"
    end
    def sort_dir = @params[:dir].to_s == "asc" ? "asc" : "desc"

    def sort(rows)
      rows.sort_by do |r|
        value = case sort_key
        when "gain" then r[:gain]
        when "margin" then r[:group] ? r[:current_margin] : r.dig(:current, :margin_pct)
        when "best_margin" then r[:group] ? r[:best_margin] : r.dig(:best, :margin_pct)
        when "price" then r[:group] ? r[:price_min] : r[:full_price]
        when "review_round" then review_round_value(r)
        when "title" then nil
        end
        next [ 0, r[:title].to_s.downcase ] if sort_key == "title"

        [ value.nil? ? 1 : 0, sort_dir == "asc" ? (value || 0) : -(value || 0) ]
      end.then { |list| sort_key == "title" && sort_dir == "desc" ? list.reverse : list }
    end

    # --- rodada em que entrou em "Para revisar" (pedido do usuário em 12/11/2026) ---

    # Para cada anúncio em "Para revisar": a rodada (aplicação real) em que ele entrou, isto é, a mais antiga de uma
    # sequência ininterrupta de rodadas que o mandaram para revisar (ou que programaram a troca para quando a promoção
    # atual acabar, e por isso ele segue em revisar até lá), terminando na última. O que a última rodada disse dele vai
    # junto (ex.: "troca programada para 29/11"). Sem registro nessa sequência, entrou depois da última rodada (mudança
    # de preço, custo, oferta ou regra): "Depois da rodada de dd/mm".
    REVIEW_KINDS = %w[revisar agendar].freeze
    REVIEW_ROUNDS_LOOKBACK = 60

    def attach_review_rounds!(rows)
      reviewing = rows.select { |r| r[:status][:key] == "para_revisar" }
      return if reviewing.empty?

      runs = @account.ml_promotion_runs.where(mode: "apply").where.not(finished_at: nil).order(started_at: :desc).limit(REVIEW_ROUNDS_LOOKBACK).to_a
      acts = @account.ml_promotion_actions.where(run_id: runs.map(&:id), item_id: reviewing.map { |r| r[:item_id] })
                     .pluck(:run_id, :item_id, :kind, :error)
      # pular porque a troca já está programada (de uma rodada anterior) também mantém a sequência
      sets = acts.select { |a| REVIEW_KINDS.include?(a[2]) || (a[2] == "pular" && a[3].to_s.include?("programad")) }.group_by(&:first).transform_values { |v| v.map { |a| a[1] }.to_set }
      last = runs.first
      last_note = acts.select { |a| last && a[0] == last.id }.to_h { |a| [ a[1], a[2] == "agendar" || a[2] == "pular" ? a[3] : nil ] }
      reviewing.each do |r|
        entry = nil
        runs.each do |run|
          break unless sets[run.id]&.include?(r[:item_id])

          entry = run
        end
        note = last_note[r[:item_id]].presence
        r[:review_round] = if entry
          { at: entry.started_at, run_id: entry.id, after_last: false, label: "Rodada de #{date(entry.started_at)}", note: note }
        else
          { at: nil, run_id: nil, after_last: true, label: last ? "Depois da rodada de #{date(last.started_at)}" : "Ainda sem rodada", note: note }
        end
      end
    end

    # Valor de ordenação: data da rodada; quem entrou depois da última rodada é o mais recente de todos.
    # "Ciente, nada a ser feito" vale enquanto o anúncio estiver em "Para revisar": quando ele sai (aplicou uma oferta que
    # cabe, mudou o limite, programou a troca…), a marca é apagada e, se voltar a precisar de revisão, ele reaparece.
    # A promoção em que o anúncio está (tipo:id:fim), para o "Ciente" valer só enquanto ela durar.
    def self.promo_key(current)
      return "sem_promocao" unless current

      o = current[:offer]
      [ o.promotion_type, o.promotion_id, o.finish_date&.to_i ].join(":")
    end

    # Tipos de "Precisa de você" (o que só o usuário resolve), na ordem do Resumo.
    # (a regra em texto saiu em 09/12/2026: na regra simples o campo não existe mais; na anterior, segue como antes)
    NEEDS = %w[limites sem_custo prejuizo catalogo].freeze
    # Situações em que "Ciente, nada a ser feito" vale: revisão e prejuízo em qualquer oferta.
    DISMISSABLE = %w[para_revisar minima_inalcancavel].freeze

    def attach_needs!(rows)
      alerts = @account.ml_catalog_checks.where(status: "analise_manual").distinct.pluck(:item_id).to_set
      rows.each do |r|
        r[:catalog_alert] = alerts.include?(r[:item_id])
        key = r[:status][:key]
        quiet = r[:manual] || r[:review_dismissed]
        r[:needs] = [
          ("limites" if key == "para_revisar" && !quiet),
          ("sem_custo" if key == "sem_custo"),
          ("prejuizo" if key == "minima_inalcancavel" && r.dig(:unreachable, :loss) && !quiet),
          # catálogo para análise: "Ciente" vale também aqui (09/12/2026), enquanto durar a mesma promoção
          ("catalogo" if r[:catalog_alert] && !r[:review_dismissed])
        ].compact
      end
    end

    # A marca "Ciente" sai quando o anúncio muda de promoção (a nova pode voltar a pedir atenção). Marca antiga (sem a
    # promoção guardada) sai quando o anúncio deixa a revisão, como antes.
    def expire_review_dismissals!(rows)
      settings = @account.ml_promotion_settings.where(item_id: rows.map { |r| r[:item_id] }).where.not(review_dismissed_at: nil)
                         .pluck(:item_id, :review_dismissed_promo).to_h
      gone = rows.select do |r|
        next false unless settings.key?(r[:item_id])

        promo = settings[r[:item_id]]
        promo ? promo != r[:promo_key] : !DISMISSABLE.include?(r[:status][:key])
      end.map { |r| r[:item_id] }
      return if gone.empty?

      @account.ml_promotion_settings.where(item_id: gone).update_all(review_dismissed_at: nil, review_dismissed_by_id: nil, review_dismissed_promo: nil)
      rows.each { |r| r[:review_dismissed] = false if gone.include?(r[:item_id]) }
    end

    def review_hidden?(r) = r[:manual] || r[:review_dismissed]

    # Filtro "Ciente": marcados em revisão, prejuízo ou catálogo para análise (e não "não automatizados").
    def dismissed_view?(r)
      r[:review_dismissed] && !r[:manual] && (DISMISSABLE.include?(r[:status][:key]) || r[:catalog_alert] || r[:current].nil?)
    end

    # Guia "Sem promoção": anúncio sem promoção de preço hoje e sem o "Ciente" marcado.
    def no_promo_view?(r) = r[:current].nil? && !r[:review_dismissed]

    # Ofertas de um anúncio sem promoção: os motivos que barraram (os 3 mais comuns), a melhor barrada (a mesma regra do
    # "Para revisar") e se ela pode ir "mesmo assim" (o Mercado Livre não recusaria).
    def no_promo_offers(cost, best, evaluated, evaluator)
      offers = evaluated.reject { |e| e[:as_is] }.select { |e| PromotionEvaluator::PRICE_TYPES.include?(e[:offer].promotion_type) }
      barred = offers.select { |e| e[:reason].present? }
      tally = barred.group_by { |e| e[:reason] }.transform_values(&:size).sort_by { |_, n| -n }
      blocked = cost && barred.select { |e| e[:margin_pct] && e[:offer].promotion_type != "SELLER_CAMPAIGN" }
        .reject { |e| PromotionActions::HARD_REASONS.any? { |h| e[:reason].to_s.start_with?(h) } }
        .max_by { |e| [ e[:margin_pct], e[:offer].finish_date.to_i ] }
      { offers: offers.size, reasons: tally.first(3).map { |reason, n| { reason: reason, offers: n } },
        blocked: blocked && short(blocked).merge(shortfall: shortfall(blocked, evaluator.rules)) }
    end

    # Motivo, em uma frase, de cada anúncio sem promoção (guia "Sem promoção").
    def attach_no_promo_reasons!(rows)
      rows.each do |r|
        next unless r[:no_promo]

        code, text = no_promo_reason(r)
        r[:no_promo] = r[:no_promo].merge(code: code, text: text)
      end
    end

    def no_promo_reason(r)
      key = r[:status][:key]
      np = r[:no_promo]
      best = r[:best]
      reasons = np[:reasons].map { |x| x[:reason] }.first(2).join("; ")
      if key == "sem_custo"
        [ "sem_custo", "Sem o custo do produto o Lunna não calcula a margem e não aplica nenhuma oferta." ]
      elsif key == "programado" && r[:scheduled]
        s = r[:scheduled]
        [ "programado", "Já tem promoção programada: #{s[:name].presence || s[:label] || 'nova promoção'} a partir de #{(Time.zone.parse(s[:effective_at].to_s) rescue nil)&.strftime('%d/%m') || 'breve'}." ]
      elsif best && r[:manual]
        [ "manual", "Você marcou \"não automatizar\", então a rotina não aplica sozinha. Cabe #{offer_phrase(best)}." ]
      elsif best
        [ "proxima_rodada", "Cabe #{offer_phrase(best)}; a rotina aplica na próxima rodada." ]
      elsif key == "minima_inalcancavel"
        r.dig(:unreachable, :loss) ? [ "prejuizo", "Prejuízo em qualquer oferta, até no preço cheio: reveja o custo ou o preço." ] :
          [ "minima", "Nem o preço cheio dá a margem mínima, então nenhuma oferta cabe." ]
      elsif np[:offers].zero?
        [ "sem_ofertas", "O Mercado Livre não oferece nenhuma promoção para este anúncio agora." ]
      elsif r[:catalog] && r[:catalog_alert]
        [ "catalogo", "Catálogo para análise: nem no preço anterior está ganhando." ]
      else
        [ "limites", "Nenhuma oferta cabe nos seus limites#{reasons.present? ? " (#{reasons})" : ''}; fica no preço cheio." ]
      end
    end

    def offer_phrase(o)
      price = ActiveSupport::NumberHelper.number_to_currency(o[:price], unit: "R$ ", separator: ",", delimiter: ".")
      margin = o[:margin_pct] ? format(" (margem %.1f%%)", o[:margin_pct]).tr(".", ",") : ""
      "#{o[:name].presence || o[:label]} a #{price}#{margin}"
    end

    def review_round_value(r)
      list = r[:group] ? Array(r[:children]) : [ r ]
      list.filter_map { |x| x[:review_round] && (x[:review_round][:at] || Time.current) }.max&.to_f
    end

    def paging
      per = @params[:per_page].to_i
      per = 50 unless PER_PAGES.include?(per)
      [ [ @params[:page].to_i, 1 ].max, per ]
    end

    def num(v) = v.nil? ? nil : format("%.2f", v.to_f).tr(".", ",")
    def date(t) = t&.in_time_zone("America/Sao_Paulo")&.strftime("%d/%m/%Y %H:%M")
  end
end
