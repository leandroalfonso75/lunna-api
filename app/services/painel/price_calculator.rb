module Painel
  # Calculadora de Preços (menu Geral, pedido do usuário em 17/12/2026).
  #
  # Para um produto (custo, peso, medidas e categoria; embalagem e outros custos já estão nas despesas operacionais), calcula em cada canal de venda conectado
  # (hoje: cada conta do Mercado Livre) o preço sugerido para a margem desejada e, num preço escolhido, o detalhamento:
  # tarifa, frete, imposto, despesas operacionais, custo, Ads e lucro antes e depois de Ads.
  #
  # Tarifa e frete vêm da API do canal, no preço testado (só leitura):
  #   - tarifa: /sites/MLB/listing_prices (categoria + tipo de anúncio);
  #   - frete pago pelo vendedor: /users/{id}/shipping_options/free (medidas, peso, preço e tipo de anúncio).
  # Os dois mudam com o preço (faixas de tarifa e de frete), então o preço sugerido é achado por aproximações sucessivas
  # até parar de mudar, e conferido no fim (se a margem não fechar, sobe até fechar).
  # Imposto, despesas e margem: os da configuração de cada conta, se o usuário não informar outros.
  class PriceCalculator
    MAX_STEPS = 12
    LISTING_TYPES = { "gold_special" => "Clássico", "gold_pro" => "Premium" }.freeze
    # Canais que o Lunna ainda não conecta: aparecem como "não conectado" (a calculadora só calcula os conectados).
    OTHER_CHANNELS = [ { key: "shopee", label: "Shopee" }, { key: "amazon", label: "Amazon" }, { key: "magalu", label: "Magalu" } ].freeze

    class Problem < StandardError; end

    def initialize(company, clients: {})
      @company = company
      @clients = clients
      @fee_cache = {}
      @ship_cache = {}
    end

    def accounts = @company.ml_accounts.order(:nickname).to_a

    # Canais conectados (com a configuração de cada conta) e os que ainda não são.
    def context
      {
        channels: accounts.map do |a|
          s = a.settings_company
          { key: "mercado_livre", label: "Mercado Livre", account_id: a.id, nickname: a.nickname,
            tax_pct: s.tax_pct.to_f, fixed_expenses_pct: s.fixed_expenses_pct.to_f,
            min_margin_pct: s.min_margin_pct&.to_f, max_margin_pct: s.max_margin_pct&.to_f }
        end,
        # Shopee conectada (17/12/2026): aparece como conectada; a comissão da Shopee entra na próxima etapa
        other_channels: OTHER_CHANNELS.map do |c|
          shops = c[:key] == "shopee" ? @company.shopee_shops.where(status: "active").map(&:label) : []
          c.merge(connected: shops.any?, shops: shops)
        end,
        listing_types: LISTING_TYPES.map { |k, v| { value: k, label: v } }
      }
    end

    # Anúncios e produtos do Lunna para pré-preencher (título, SKU ou código).
    def search(query)
      q = query.to_s.strip
      return [] if q.size < 2

      like = "%#{ActiveRecord::Base.sanitize_sql_like(q)}%"
      items = MlItem.where(ml_account_id: accounts.map(&:id)).where.not(status: "closed")
                    .where("title ILIKE :q OR sku ILIKE :q OR item_id ILIKE :q", q: like).order(sold_quantity: :desc).limit(8)
                    .map { |i| { kind: "anuncio", id: i.item_id, title: i.title, sku: i.sku, thumbnail: i.thumbnail, price: i.price&.to_f } }
      products = @company.catalog_products.where("name ILIKE :q OR sku ILIKE :q", q: like).order(updated_at: :desc).limit(6)
                         .map { |p| { kind: "produto", id: p.id, title: p.name, sku: p.sku, thumbnail: nil, price: nil } }
      items + products
    end

    # Pré-preenchimento a partir de um anúncio (categoria, tipo, preço, medidas do pacote) ou de um produto do Lunna.
    def load(kind:, id:)
      kind.to_s == "produto" ? load_product(id) : load_item(id)
    end

    # Categorias prováveis para um texto (preditor do Mercado Livre), com o caminho completo.
    def categories(query)
      return [] if query.to_s.strip.size < 3

      client = any_client
      Array(client.domain_discovery(query.to_s.squish.first(120), limit: 6)).filter_map { |r| r["category_id"] }.uniq.first(6)
        .map { |id| category_info(client, id) }
    end

    # params: cost, units, weight_kg, height, width, length, category_id, ads_pct,
    #         tax_pct, fixed_pct, target_margin_pct (vazios = os da conta), round90,
    #         channels: [ { account_id, listing_type, shipping (auto|manual), shipping_cost, fee_pct (manual), price } ]
    def quote(params)
      input = normalize(params)
      chans = Array(params[:channels]).map { |c| c.respond_to?(:to_unsafe_h) ? c.to_unsafe_h : c.to_h }.map(&:with_indifferent_access)
      by_id = accounts.index_by(&:id)
      { channels: chans.filter_map { |c| (a = by_id[c[:account_id].to_s]) && quote_channel(a, c, input) },
        at: Time.current }
    end

    private

    def normalize(p)
      num = ->(k) { v = p[k]; v.blank? ? nil : v.to_s.tr(",", ".").to_f }
      {
        cost: num.(:cost).to_f,
        units: [ num.(:units).to_i, 1 ].max,
        weight_kg: num.(:weight_kg), height: num.(:height), width: num.(:width), length: num.(:length),
        category_id: p[:category_id].presence, ads_pct: num.(:ads_pct).to_f,
        tax_pct: num.(:tax_pct), fixed_pct: num.(:fixed_pct), target_margin_pct: num.(:target_margin_pct),
        round90: ActiveModel::Type::Boolean.new.cast(p[:round90]) != false
      }
    end

    def quote_channel(account, chan, input)
      s = account.settings_company
      rates = {
        tax: input[:tax_pct] || s.tax_pct.to_f, fixed: input[:fixed_pct] || s.fixed_expenses_pct.to_f, ads: input[:ads_pct],
        target: input[:target_margin_pct] || s.min_margin_pct.to_f, min: s.min_margin_pct&.to_f
      }
      type = LISTING_TYPES.key?(chan[:listing_type].to_s) ? chan[:listing_type].to_s : "gold_special"
      ctx = { account: account, type: type, input: input, rates: rates, chan: chan, warnings: [] }
      ctx[:warnings] << "Escolha a categoria para o Lunna buscar a tarifa do Mercado Livre." unless input[:category_id] || chan[:fee_pct].present?
      if auto_shipping?(chan) && !dims(input)
        ctx[:warnings] << "Informe peso e medidas da embalagem para o Lunna calcular o frete."
      end

      suggested = suggest(ctx)
      rounded = suggested && input[:round90] ? round90(suggested) : suggested
      chosen = chan[:price].present? ? chan[:price].to_s.tr(",", ".").to_f : rounded
      {
        key: "mercado_livre", label: "Mercado Livre", account_id: account.id, nickname: account.nickname,
        listing_type: type, listing_label: LISTING_TYPES[type], rates: rates,
        suggested_price: suggested&.round(2), suggested_rounded: rounded&.round(2),
        result: chosen&.positive? ? evaluate(ctx, chosen) : nil,
        warnings: ctx[:warnings].uniq
      }
    end

    # Preço para a margem desejada (depois de Ads): P = (custo do produto + parte fixa da tarifa + frete) / (1 − %s), com
    # tarifa e frete consultados no próprio P, até estabilizar; no fim, sobe de centavo em real até a margem fechar.
    def suggest(ctx)
      r = ctx[:rates]
      pct = (r[:tax] + r[:fixed] + r[:ads] + r[:target]) / 100.0
      return nil if pct >= 1

      base = unit_costs(ctx[:input])
      price = [ base / [ 1 - pct - 0.15, 0.05 ].max, 1.0 ].max
      MAX_STEPS.times do
        fee = fee_at(ctx, price)
        ship = ship_at(ctx, price)
        fee_pct = fee[:pct].to_f / 100.0
        fee_fixed = [ fee[:amount].to_f - price * fee_pct, 0 ].max
        denom = 1 - pct - fee_pct
        return nil if denom <= 0

        nxt = ((base + fee_fixed + ship[:amount].to_f) / denom).round(2)
        break price = nxt if (nxt - price).abs < 0.01

        price = nxt
      end
      # conferência: com tarifa e frete do preço final, a margem precisa fechar (faixas podem saltar)
      8.times do
        ev = evaluate(ctx, price)
        break if ev[:margin_after_ads_pct] >= r[:target] - 0.005

        price = (price * 1.01 + 0.5).round(2)
      end
      price
    end

    def evaluate(ctx, price)
      input = ctx[:input]
      r = ctx[:rates]
      fee = fee_at(ctx, price)
      ship = ship_at(ctx, price)
      cost = input[:cost] * input[:units]
      tax = price * r[:tax] / 100.0
      fixed = price * r[:fixed] / 100.0
      ads = price * r[:ads] / 100.0
      before = price - fee[:amount].to_f - ship[:amount].to_f - tax - fixed - cost
      after = before - ads
      pct = ->(v) { (v / price * 100).round(2) }
      {
        price: price.round(2),
        fee: fee.merge(amount: fee[:amount].to_f.round(2)), shipping: ship.merge(amount: ship[:amount].to_f.round(2)),
        tax: tax.round(2), fixed_expenses: fixed.round(2), cost: cost.round(2),
        profit_before_ads: before.round(2), margin_before_ads_pct: pct.(before),
        ads: ads.round(2), profit_after_ads: after.round(2), margin_after_ads_pct: pct.(after),
        below_min: r[:min] ? pct.(after) < r[:min] : false, loss: after.negative?
      }
    end

    def unit_costs(input) = input[:cost] * input[:units]

    # Tarifa no preço: manual (%), ou a da API do ML para a categoria e o tipo de anúncio.
    def fee_at(ctx, price)
      manual = ctx[:chan][:fee_pct]
      if manual.present?
        p = manual.to_s.tr(",", ".").to_f
        return { amount: price * p / 100.0, pct: p, fixed: 0.0, source: "informada por você" }
      end
      cat = ctx[:input][:category_id]
      return { amount: 0.0, pct: 0.0, fixed: 0.0, source: "sem categoria", missing: true } unless cat

      key = [ cat, ctx[:type], price.round(2) ]
      @fee_cache[key] ||= begin
        data = client(ctx[:account]).listing_prices(price: price.round(2), listing_type_id: ctx[:type], category_id: cat)
        data = data.first if data.is_a?(Array)
        det = data.to_h["sale_fee_details"].to_h
        { amount: data.to_h["sale_fee_amount"].to_f, pct: det["percentage_fee"].to_f, fixed: det["fixed_fee"].to_f,
          source: "Mercado Livre · tarifa da categoria (#{LISTING_TYPES[ctx[:type]]})" }
      rescue Ml::Client::Error => e
        ctx[:warnings] << "Não consegui consultar a tarifa no Mercado Livre (#{e.message.truncate(80)}): informe a tarifa (%) manualmente."
        { amount: 0.0, pct: 0.0, fixed: 0.0, source: "não consultada", missing: true }
      end
    end

    # Frete pago pelo vendedor no preço: manual (R$), ou o do frete grátis do ML para as medidas e o peso.
    def ship_at(ctx, price)
      chan = ctx[:chan]
      return { amount: chan[:shipping_cost].to_s.tr(",", ".").to_f, source: "informado por você" } unless auto_shipping?(chan)

      d = dims(ctx[:input])
      return { amount: 0.0, source: "sem peso e medidas", missing: true } unless d

      key = [ ctx[:account].id, d, ctx[:type], price.round(2) ]
      @ship_cache[key] ||= begin
        data = client(ctx[:account]).shipping_free_estimate(ctx[:account].seller_id, dimensions: d, item_price: price.round(2), listing_type_id: ctx[:type])
        cov = data.dig("coverage", "all_country").to_h
        { amount: cov["list_cost"].to_f, source: "Mercado Livre · frete grátis pago por você (peso faturado #{cov['billable_weight'] || '—'} g)",
          discount_pct: cov.dig("discount", "rate") && (cov.dig("discount", "rate").to_f * 100).round }
      rescue Ml::Client::Error => e
        ctx[:warnings] << "Não consegui consultar o frete no Mercado Livre (#{e.message.truncate(80)}): informe o frete manualmente."
        { amount: 0.0, source: "não consultado", missing: true }
      end
    end

    def auto_shipping?(chan) = chan[:shipping].to_s != "manual"

    # "AxLxC,gramas" (altura x largura x comprimento, em cm; peso em gramas).
    def dims(input)
      vals = input.values_at(:height, :width, :length, :weight_kg)
      return nil unless vals.all? { |v| v.to_f.positive? }

      "#{input[:height].ceil}x#{input[:width].ceil}x#{input[:length].ceil},#{(input[:weight_kg] * 1000).round}"
    end

    # Arredonda para cima até terminar em ,90 (ex.: 87,13 → 87,90; 87,95 → 88,90).
    def round90(price)
      v = price.floor + 0.90
      v += 1 if v < price - 0.0001
      v.round(2)
    end

    # --- pré-preenchimento ---

    def load_item(item_id)
      item = MlItem.where(ml_account_id: accounts.map(&:id)).find_by!(item_id: item_id.to_s)
      full = (client(item.ml_account).item_with_variation_attrs(item.item_id) rescue {})
      attrs = Array(full["attributes"]).to_h { |a| [ a["id"], a["value_struct"] || a["value_name"] ] }
      num = ->(v, unit) { v.is_a?(Hash) ? convert(v["number"], v["unit"], unit) : convert(v.to_s.to_f, v.to_s[/[a-z]+/i], unit) }
      dims = full.dig("shipping", "dimensions").to_s.match(/(\d+)x(\d+)x(\d+),(\d+)/)
      cost = Olist::UnitCost.for_skus(@company, [ item.sku ], account: item.ml_account)[item.sku]&.value
      {
        title: item.title, sku: item.sku, item_id: item.item_id, account_id: item.ml_account_id, price: item.price&.to_f,
        listing_type: item.listing_type_id, cost: cost&.to_f&.round(2),
        category: item.category_id && category_info(client(item.ml_account), item.category_id),
        height: attrs["SELLER_PACKAGE_HEIGHT"] ? num.(attrs["SELLER_PACKAGE_HEIGHT"], "cm") : dims && dims[1].to_f,
        width: attrs["SELLER_PACKAGE_WIDTH"] ? num.(attrs["SELLER_PACKAGE_WIDTH"], "cm") : dims && dims[2].to_f,
        length: attrs["SELLER_PACKAGE_LENGTH"] ? num.(attrs["SELLER_PACKAGE_LENGTH"], "cm") : dims && dims[3].to_f,
        weight_kg: attrs["SELLER_PACKAGE_WEIGHT"] ? num.(attrs["SELLER_PACKAGE_WEIGHT"], "kg") : dims && (dims[4].to_f / 1000)
      }
    end

    def load_product(id)
      p = @company.catalog_products.find(id)
      {
        title: p.name, sku: p.sku, cost: p.cost_price&.to_f, category: nil, listing_type: nil, price: nil,
        weight_kg: (p.weight_gross || p.weight_net)&.to_f, height: p.package_height&.to_f, width: p.package_width&.to_f,
        length: p.package_length&.to_f
      }
    end

    def convert(value, unit, to)
      v = value.to_f
      return nil unless v.positive?

      case [ unit.to_s.downcase, to ]
      when [ "mm", "cm" ] then v / 10.0
      when [ "m", "cm" ] then v * 100.0
      when [ "g", "kg" ] then v / 1000.0
      else v
      end.round(3)
    end

    def category_info(client, id)
      data = client.category(id)
      { id: id, name: data["name"], path: Array(data["path_from_root"]).map { |x| x["name"] }.join(" › ") }
    rescue Ml::Client::Error
      { id: id, name: id, path: id }
    end

    # --- clientes do Mercado Livre (um por conta) ---

    def any_client
      acc = accounts.first or raise Problem, "Conecte uma conta do Mercado Livre para buscar categorias."
      client(acc)
    end

    def client(account)
      @clients[account.id] ||= begin
        Ml::OAuth.refresh!(account)
        Ml::Client.new(access_token: account.access_token)
      end
    end
  end
end
