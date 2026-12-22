module Stock
  # Estoque do Lunna no anúncio do Mercado Livre (pedido do dono em 17/12/2026).
  #
  # Para os anúncios cujo estoque é controlado pelo Lunna (o produto do Lunna, ou cada componente do kit, tem o razão do
  # Lunna para a conta: Stock::Ledger), o Lunna grava no ML o saldo disponível: produto = saldo; kit = menor saldo dos
  # componentes ÷ unidades do componente no kit, para baixo. Nunca mexe em anúncio do Full (o estoque é do ML) nem em SKU
  # controlado pelo ERP. Saldo zerado grava 0 (o ML pausa o anúncio sozinho) e, ao repor, volta.
  #
  # Roda na hora a cada mudança no estoque do Lunna, só nos SKUs afetados (Stock::Record.refresh! põe na fila), e numa
  # conferência 4 vezes ao dia (00:00, 06:00, 12:00 e 18:00) com todos. O número atual de cada anúncio vem da
  # sincronização do ML (a cada 5 min), então alteração feita à mão no ML também é corrigida na conferência.
  # Só nas contas com "Atualizar o estoque no Mercado Livre" ligado. Cada gravação fica em ml_stock_syncs.
  # LUNNA_ML_STOCK_WRITES=off (o Lunna local): só registra o que faria, sem gravar no ML.
  #
  # Estoque do ERP (22/12/2026, pedido do dono): na conta com "Incluir os produtos do ERP" ligado (a conta que não tem a
  # integração do próprio Olist), os SKUs do ERP também recebem o disponível do ERP: produto = disponível; kit do ERP =
  # menor disponível dos componentes ÷ unidades. Desconta as vendas das contas com essa opção que ainda não têm nota de
  # saída emitida no ERP pelo Lunna (a nota é que baixa o estoque do ERP; antes dela o ERP ainda conta a unidade vendida).
  # Negativo vai como 0. Anúncio pausado por falta de estoque só recebe estoque (e o ML o reativa) com "Reativar
  # anúncios pausados por falta de estoque" ligado; pausado à mão nunca é mexido nos SKUs do ERP.
  class MlSync
    Change = Struct.new(:item_id, :variation_id, :sku, :before, :after, :title, keyword_init: true)
    PENDING_DAYS = 15 # vendas sem nota no ERP mais antigas que isso não são descontadas
    SIMULATED = "simulado: este ambiente não grava estoque no Mercado Livre (LUNNA_ML_STOCK_WRITES=off)".freeze

    def self.writes_blocked? = ENV["LUNNA_ML_STOCK_WRITES"].to_s.strip.downcase == "off"

    # SKUs cujo saldo muda quando o estoque deste produto muda: os dele (e das variações) e os dos kits que usam algum
    # deles como componente (até 3 níveis de kit dentro de kit).
    def self.affected_skus(product)
      return [] unless product

      skus = ([ product.sku ] + product.variations.map { |v| v["sku"] }).compact_blank.to_set
      kits = product.company.catalog_products.where(source: "lunna").to_a
      3.times do
        before = skus.size
        kits.each do |k|
          comps = Array(k.kit_components).map { |c| c["sku"] } + Array(k.common_components).map { |c| c["sku"] }
          skus << k.sku if k.sku.present? && comps.any? { |c| skus.include?(c) }
          k.variations.each do |v|
            vc = Array(v["components"]).map { |c| c["sku"] } + Array(k.common_components).map { |c| c["sku"] }
            skus << v["sku"] if v["kit"] && v["sku"].present? && vc.any? { |c| skus.include?(c) }
          end
        end
        break if skus.size == before
      end
      skus.to_a
    end

    # erp:/reactivate: força as opções (prévia do que mudaria ao ligar); nil = o que está salvo na conta.
    def initialize(account, client: nil, skus: nil, erp: nil, reactivate: nil)
      @account = account
      @erp = erp.nil? ? account.stock_sync_erp : erp
      @reactivate = reactivate.nil? ? account.stock_sync_reactivate : reactivate
      @client = client
      @deduction = Stock::SalesDeduction.new(account)
      @balances = {}
      @skus = skus&.to_set
    end

    # Anúncios cujo estoque o Lunna cuida nesta conta: [{ item_id, variation_id, title, sku, current, target, source,
    # paused }], com as variações. source: "lunna" ou "erp".
    def targets
      items.flat_map do |item|
        if item.variations_count.to_i > 1
          variation_targets(item)
        else
          target, source = target_for(item.sku, item)
          target.nil? ? [] : [ row(item, nil, item.sku, item.available_quantity.to_i, target, source) ]
        end
      end
    end

    # O que mudaria agora (atual ≠ saldo do Lunna).
    def plan = targets.reject { |t| t[:current] == t[:target] }

    # Grava no ML o que mudou; => quantidade de anúncios/variações gravados de fato (simulado ou recusado não conta).
    # skus: só os anúncios desses SKUs (atualização na hora); nil = todos (conferência).
    def apply!(reason:, skus: nil)
      @skus = skus&.to_set if skus
      plan.group_by { |c| c[:item_id] }.sum do |item_id, list|
        write!(item_id, list, reason) ? list.size : 0
      end
    end

    private

    def items
      scope = @account.ml_items.where(status: %w[active paused]).where.not(logistic_type: "fulfillment").order(:item_id)
      # na hora: só os anúncios dos SKUs afetados (e os de variações do modelo antigo, que guardam o SKU em cada variação)
      scope = scope.where(sku: @skus.to_a).or(scope.where("variations_count > 1")) if @skus
      scope.to_a
    end

    # Anúncio no modelo antigo de variações: lê as variações do ML (SKU de cada uma) e compara com o saldo de cada SKU.
    def variation_targets(item)
      data = client.item_with_variation_attrs(item.item_id)
      Array(data["variations"]).filter_map do |v|
        sku = v["seller_custom_field"].presence || Array(v["attributes"]).find { |a| a["id"] == "SELLER_SKU" }&.dig("value_name")
        next if @skus && !@skus.include?(sku)

        target, source = target_for(sku, item)
        next if target.nil?

        row(item, v["id"], sku, v["available_quantity"].to_i, target, source)
      end
    rescue Ml::Client::Error => e
      Rails.logger.warn("Stock::MlSync variações #{item.item_id}: #{e.message}")
      []
    end

    def row(item, variation_id, sku, current, target, source)
      { item_id: item.item_id, variation_id: variation_id, title: item.title, sku: sku, current: current, target: target,
        source: source, paused: item.status == "paused" }
    end

    # [número, "lunna" | "erp"], ou nil quando o Lunna não cuida do estoque deste anúncio.
    def target_for(sku, item)
      lunna = available_for(sku)
      return [ lunna, "lunna" ] unless lunna.nil?
      return nil unless @erp && erp_item?(item)

      erp = erp_available(sku)
      erp.nil? ? nil : [ erp, "erp" ]
    end

    # Ativo, ou pausado por falta de estoque com a opção de reativar ligada. Pausado à mão: nunca.
    def erp_item?(item)
      return true if item.status == "active"

      @reactivate && Array(item.sub_status).include?("out_of_stock")
    end

    # Disponível do SKU no ERP, menos as vendas ainda sem nota; nil quando o SKU não está no ERP (ou é um pai de variações).
    def erp_available(sku)
      return nil if sku.blank?

      product = erp_products[sku]
      return nil if product.nil? || product.variation_kind == "P"

      parts = erp_parts(product, 1)
      return nil if parts.nil?

      units = parts.map { |p, qty| (erp_free(p) / qty).floor }
      [ units.min, 0 ].max
    end

    # [[produto do ERP, unidades]] — o próprio produto, ou os componentes do kit; nil se o kit não puder ser lido.
    def erp_parts(product, qty)
      return [ [ product, qty.to_f ] ] unless product.kind == "K"

      comps = Array(product.kit_components)
      return nil if comps.empty?

      comps.map do |c|
        part = erp_by_id[c["id"].to_i]
        q = c["quantity"].to_f
        return nil if part.nil? || q <= 0

        [ part, q * qty ]
      end
    end

    def erp_free(product) = product.stock_available.to_f - pending[product.olist_id].to_f

    # SKU → produto do ERP; com SKU repetido, vale o que não está excluído.
    def erp_products
      @erp_products ||= OlistProduct.where(company_id: @account.company_id).where.not(sku: [ nil, "" ]).to_a
                                    .group_by(&:sku).transform_values { |list| list.find { |p| p.status != "E" } || list.first }
    end

    def erp_by_id = @erp_by_id ||= OlistProduct.where(company_id: @account.company_id).index_by(&:olist_id)

    # Unidades vendidas (por produto do ERP) nas contas com o estoque do ERP ligado, pagas nos últimos PENDING_DAYS dias,
    # que ainda não têm a nota de saída emitida no ERP pelo Lunna.
    def pending
      @pending ||= begin
        ids = @account.company.ml_accounts.where(stock_sync_erp: true).pluck(:id) | [ @account.id ]
        done = ErpInvoice.where(ml_account_id: ids, status: "emitida").select(:order_id)
        rows = MlOrderItem.joins(:ml_order).merge(MlOrder.where(ml_account_id: ids, status: "paid").where(date_created: PENDING_DAYS.days.ago..))
                          .where.not(order_id: done).pluck(:sku, :quantity)
        rows.each_with_object(Hash.new(0)) do |(sku, qty), sum|
          product = sku.present? && erp_products[sku]
          next unless product

          Array(erp_parts(product, qty.to_i)).each { |part, units| sum[part.olist_id] += units }
        end
      end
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
