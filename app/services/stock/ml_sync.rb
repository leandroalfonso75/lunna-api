module Stock
  # Estoque do Lunna no anúncio do Mercado Livre (pedido do dono em 17/12/2026).
  #
  # Para os anúncios cujo estoque é controlado pelo Lunna (o produto do Lunna, ou cada componente do kit, tem o razão do
  # Lunna para a conta: Stock::Ledger), o Lunna grava no ML o saldo disponível: produto = saldo; kit = menor saldo dos
  # componentes ÷ unidades do componente no kit, para baixo. Nunca mexe em anúncio do Full (o estoque é do ML) nem em SKU
  # controlado pelo ERP. Saldo zerado grava 0 (o ML pausa o anúncio sozinho) e, ao repor, volta.
  #
  # Roda a cada mudança no estoque do Lunna (Stock::Record.refresh! põe na fila) e numa conferência a cada 30 minutos.
  # Só nas contas com "Atualizar o estoque no Mercado Livre" ligado. Cada gravação fica em ml_stock_syncs.
  # LUNNA_ML_STOCK_WRITES=off (o Lunna local): só registra o que faria, sem gravar no ML.
  class MlSync
    Change = Struct.new(:item_id, :variation_id, :sku, :before, :after, :title, keyword_init: true)
    SIMULATED = "simulado: este ambiente não grava estoque no Mercado Livre (LUNNA_ML_STOCK_WRITES=off)".freeze

    def self.writes_blocked? = ENV["LUNNA_ML_STOCK_WRITES"].to_s.strip.downcase == "off"

    def initialize(account, client: nil)
      @account = account
      @client = client
      @deduction = Stock::SalesDeduction.new(account)
      @balances = {}
    end

    # Anúncios controlados pelo Lunna nesta conta: [{ item_id, title, sku, current, target, full }], com as variações.
    def targets
      items.flat_map do |item|
        if item.variations_count.to_i > 1
          variation_targets(item)
        else
          target = available_for(item.sku)
          target.nil? ? [] : [ { item_id: item.item_id, variation_id: nil, title: item.title, sku: item.sku, current: item.available_quantity.to_i, target: target } ]
        end
      end
    end

    # O que mudaria agora (atual ≠ saldo do Lunna).
    def plan = targets.reject { |t| t[:current] == t[:target] }

    # Grava no ML o que mudou; => quantidade de anúncios/variações gravados de fato (simulado ou recusado não conta).
    def apply!(reason:)
      plan.group_by { |c| c[:item_id] }.sum do |item_id, list|
        write!(item_id, list, reason) ? list.size : 0
      end
    end

    private

    def items
      @account.ml_items.where(status: %w[active paused]).where.not(logistic_type: "fulfillment").order(:item_id).to_a
    end

    # Anúncio no modelo antigo de variações: lê as variações do ML (SKU de cada uma) e compara com o saldo de cada SKU.
    def variation_targets(item)
      data = client.item_with_variation_attrs(item.item_id)
      Array(data["variations"]).filter_map do |v|
        sku = v["seller_custom_field"].presence || Array(v["attributes"]).find { |a| a["id"] == "SELLER_SKU" }&.dig("value_name")
        target = available_for(sku)
        next if target.nil?

        { item_id: item.item_id, variation_id: v["id"], title: item.title, sku: sku, current: v["available_quantity"].to_i, target: target }
      end
    rescue Ml::Client::Error => e
      Rails.logger.warn("Stock::MlSync variações #{item.item_id}: #{e.message}")
      []
    end

    # Saldo disponível do SKU pelo Lunna, ou nil quando o SKU não é do Lunna (ou alguma parte é do ERP).
    def available_for(sku)
      return nil if sku.blank?

      parts = @deduction.parts(sku, 1)
      return nil if parts.empty?

      units = parts.map do |product, key, qty|
        ledger = Stock::Ledger.for(product, @account)
        return nil if ledger == :erp || qty.to_f <= 0

        (balance(product, key, ledger) / qty.to_f).floor
      end
      [ units.min, 0 ].max
    end

    def balance(product, key, ledger)
      @balances[[ product.id, key, ledger ]] ||= Stock::Ledger.fifo(product, key, ledger).balance.to_f
    end

    def write!(item_id, list, reason)
      body = if list.first[:variation_id]
        { variations: list.map { |c| { id: c[:variation_id], available_quantity: c[:target] } } }
      else
        { available_quantity: list.first[:target] }
      end
      error = nil
      if self.class.writes_blocked?
        error = SIMULATED
      else
        begin
          client.update_item(item_id, body)
          @account.ml_items.where(item_id: item_id).update_all(available_quantity: list.first[:target]) unless list.first[:variation_id]
        rescue Ml::Client::Error => e
          error = e.message.truncate(250)
        end
      end
      list.each do |c|
        @account.ml_stock_syncs.create!(item_id: item_id, variation_id: c[:variation_id], sku: c[:sku], before: c[:current], after: c[:target],
                                        reason: reason, ok: error.nil?, error: error)
      end
      error.nil?
    end

    def client
      @client ||= begin
        Ml::OAuth.refresh!(@account)
        Ml::Client.new(access_token: @account.access_token)
      end
    end
  end
end
