# Lê as movimentações de estoque do Olist (Suprimentos > Controle de Estoque) e calcula
# o custo PEPS de cada produto. Roda em lotes: produtos nunca lidos primeiro, depois os
# cujo saldo mudou desde o último cálculo ou que não são relidos há mais de 1 dia.
# Sem permissão no Olist (403), registra isso na conexão e tenta de novo só a cada 30 min.
module Olist
  class SyncCosts
    BATCH = 40
    RECHECK = 1.day
    FORBIDDEN_RETRY = 30.minutes

    RETRY_LIMIT = 20 # mais que isso numa rodada não é passageiro: fica para a próxima
    RETRY_PAUSE = 5

    def initialize(connection, client: Olist::Client.new(connection), sleeper: ->(s) { sleep(s) })
      @connection = connection
      @client = client
      @sleeper = sleeper
    end

    # código e resumo da resposta do Olist no log (o corpo vem só da API; o token vai no cabeçalho, nunca aqui)
    def log_failure(product, error)
      status = error.respond_to?(:status) ? error.status : nil
      detail = error.respond_to?(:body) ? error.body.to_s.gsub(/\s+/, " ").first(160) : error.message.to_s.first(160)
      Rails.logger.warn("Olist::SyncCosts: produto #{product.olist_id} (#{error.class}, status #{status || 'sem resposta'}): #{detail}")
    end

    def call
      return if throttled?

      products = candidates.to_a
      failed = false

      retry_later = []
      products.each do |product|
        sync_product(product)
      rescue Olist::Client::Forbidden
        return @connection.update!(costs_status: "forbidden", costs_checked_at: Time.current)
      rescue Olist::Client::Error, Olist::OAuth::Error => e
        log_failure(product, e)
        retry_later << product
      end
      # recusa passageira (ex.: excesso de consultas logo depois de uma publicação): tenta de novo na mesma rodada, uma vez,
      # depois de uma pausa (14/12/2026)
      if retry_later.any? && retry_later.size <= RETRY_LIMIT
        @sleeper.call(RETRY_PAUSE)
        retry_later.each do |product|
          sync_product(product)
          Rails.logger.info("Olist::SyncCosts: produto #{product.olist_id} ok na segunda tentativa")
        rescue Olist::Client::Forbidden
          return @connection.update!(costs_status: "forbidden", costs_checked_at: Time.current)
        rescue Olist::Client::Error, Olist::OAuth::Error => e
          log_failure(product, e)
          failed = true
        end
      elsif retry_later.any?
        failed = true
      end

      @connection.update!(costs_status: failed ? "error" : "ok", costs_checked_at: Time.current)
    end

    private

    def throttled?
      @connection.costs_status == "forbidden" && @connection.costs_checked_at.present? &&
        @connection.costs_checked_at > FORBIDDEN_RETRY.ago
    end

    def candidates
      OlistProduct.where(company_id: @connection.company_id).where.not(variation_kind: "P").where.not(status: "E")
        .where("movements_synced_at IS NULL OR movements_synced_at < ? OR fifo_balance_at_calc IS DISTINCT FROM stock_balance", RECHECK.ago)
        .order(Arel.sql("movements_synced_at ASC NULLS FIRST")).limit(BATCH)
    end

    def sync_product(product)
      items = @client.all_stock_movements(product.olist_id)
      now = Time.current
      rows = items.filter_map { |item| row_for(product, item, now) }

      OlistStockMovement.transaction do
        OlistStockMovement.where(company_id: product.company_id, olist_product_id: product.olist_id).delete_all
        OlistStockMovement.insert_all(rows) if rows.any?
      end

      calculate(product, now)
    end

    # Recalcula o PEPS de um produto a partir das movimentações já guardadas (sem chamar o Olist).
    # Útil quando a regra de cálculo muda.
    def recalculate(product)
      calculate(product, Time.current)
    end

    public :recalculate

    def calculate(product, now)
      movements = OlistStockMovement.where(company_id: product.company_id, olist_product_id: product.olist_id).map do |m|
        { id: m.movement_id, deposit_id: m.deposit_id, kind: m.kind, quantity: m.quantity, price: m.price,
          moved_at: m.moved_at, origin: m.origin, note: m.note }
      end
      ledger = ledger_deposits(product)
      stock, complete = current_stock(product, movements, ledger)
      result = Olist::Fifo.call(movements, ledger_deposit_ids: ledger, current_stock: stock, stock_complete: complete)
      store(product, result, now)
    end

    # Estoque real da empresa: saldo do Olist + Full do Mercado Livre (mesma soma da tela Produtos).
    # => [estoque, completo?]. Completo quando o Full foi lido ou o produto não tem movimento no depósito do Full.
    # O Full de um kit (ex.: secador + difusor) também é estoque dos componentes, na quantidade do kit (correção de
    # 14/11/2026: o LS-SC13-110 tinha 333 unidades no Full dentro do kit LS-SC13-DIF-110 fora da conta, e o PEPS pulava
    # a entrada de 04/08 a R$ 78,00).
    def current_stock(product, movements, ledger)
      company = @connection.company
      kits = company.olist_products.where(kind: "K").where.not(sku: [ nil, "" ])
                    .where("kit_components @> ?", [ { id: product.olist_id } ].to_json).pluck(:sku, :kit_components)
      fulls = Olist::FullStock.for_skus(company, [ product.sku ] + kits.map(&:first))
      full = fulls[product.sku]
      in_kits = kits.sum do |sku, comps|
        qty = Array(comps).find { |c| c["id"].to_i == product.olist_id }&.dig("quantity").to_f
        fulls[sku]&.total.to_f * qty
      end
      uses_full = movements.any? { |m| ledger.include?(m[:deposit_id]) }
      [ product.stock_balance.to_f + full&.total.to_f + in_kits, full.present? || in_kits.positive? || !uses_full ]
    end

    def row_for(product, item, now)
      return nil if item["id"].blank? || OlistStockMovement::KINDS.exclude?(item["tipo"])

      {
        company_id: product.company_id, olist_product_id: product.olist_id, movement_id: item["id"], deposit_id: item["idDeposito"],
        kind: item["tipo"], quantity: item["quantidade"] || 0, price: item["preco"], moved_at: parse_time(item["data"]),
        origin: item["origem"], note: item["observacao"].to_s.truncate(255), created_at: now, updated_at: now
      }
    end

    # Depósitos que o Olist não conta no saldo (Full ML): só as saídas (vendas) são registradas ali.
    def ledger_deposits(product)
      (product.stock_deposits || []).select { |deposit| deposit["desconsiderar"] }.filter_map { |deposit| deposit["id"] }
    end

    def store(product, result, now)
      product.update!(
        fifo_unit_cost: result.unit_cost, fifo_last_entry_cost: result.last_entry_cost, fifo_stock_value: result.stock_value, fifo_units: result.units,
        fifo_units_without_cost: result.units_without_cost, fifo_shortfall: result.shortfall,
        fifo_layers: result.layers.map { |layer| layer_json(layer) },
        fifo_balance_at_calc: product.stock_balance, fifo_calculated_at: now, movements_synced_at: now
      )
    end

    def layer_json(layer)
      { moved_at: layer.moved_at, quantity: layer.quantity.to_f, remaining: layer.remaining.to_f,
        unit_cost: layer.unit_cost&.to_f, origin: layer.origin }
    end

    # O Olist devolve "aaaa-mm-dd hh:mm:ss" no horário de Brasília.
    def parse_time(value)
      return nil if value.blank?

      ActiveSupport::TimeZone["America/Sao_Paulo"].parse(value)
    end
  end
end
