# Grava um lançamento de estoque no Lunna (14/12/2026). Cada conta no modo Lunna tem o seu razão (produto + conta); o
# produto com "Controle de estoque único" (origem Lunna) tem um razão só, sem conta. O saldo e o custo PEPS saem do
# razão (Stock::Ledger/Fifo); no razão único eles também vão para o cadastro do produto (estoque e custo).
module Stock
  class Record
    class Invalid < StandardError; end

    def self.call(product, attrs, user: nil) = new(product, user).call(attrs)
    def self.refresh!(product, variation_key, ledger = nil) = new(product, nil).refresh!(variation_key, ledger)

    def initialize(product, user)
      @product = product
      @user = user
    end

    def call(attrs)
      key = attrs[:variation_key].presence
      raise Invalid, "Variação não encontrada." if key && @product.variations.none? { |v| v["key"] == key }
      raise Invalid, "Este produto tem variações: escolha a variação do lançamento." if key.nil? && @product.variations.any?

      ledger = ledger_for(attrs[:ml_account_id].presence)
      movement = nil
      StockMovement.transaction do
        seed_opening!(key, ledger)
        movement = StockMovement.create!(company: @product.company, catalog_product: @product, variation_key: key, user: @user, ml_account_id: ledger,
                                         kind: attrs[:kind].to_s.upcase, quantity: num(attrs[:quantity]), unit_cost: num(attrs[:unit_cost]),
                                         moved_on: attrs[:moved_on].presence || Date.current, deposit: attrs[:deposit].presence,
                                         note: attrs[:note].to_s.strip.presence, origin: attrs[:origin].presence || "manual")
        refresh!(key, ledger)
      end
      movement.reload
    rescue ActiveRecord::RecordInvalid => e
      raise Invalid, e.record.errors.full_messages.join(", ")
    end

    def refresh!(key, ledger)
      movements = Stock::Ledger.movements(@product, key, ledger).to_a
      fifo = Stock::Fifo.call(movements)
      movements.each { |m| m.update_column(:balance_after, m.balance_after) if m.balance_after_changed? }
      # estoque do Lunna no anúncio do ML: na hora, só os anúncios deste produto e dos kits que usam ele (18/12/2026)
      Stock::MlSyncJob.perform_later(@product.company_id, "mudança no estoque", @product.id)
      return fifo unless ledger.nil? # razão de uma conta: o saldo fica no razão (cada conta cuida do seu)

      if key
        @product.variations = @product.variations.map { |v| v["key"] == key ? v.merge("stock" => fifo.balance, "cost" => fifo.unit_cost) : v }
      else
        @product.initial_stock = fifo.balance
        @product.cost_price = fifo.unit_cost if fifo.unit_cost
      end
      @product.save!
      fifo
    end

    private

    def ledger_for(account_id)
      if @product.stock_unified
        raise Invalid, "Este produto tem controle de estoque único pelo ERP: lance a movimentação no ERP." unless @product.stock_unified_source == "lunna"

        return nil
      end
      raise Invalid, "Escolha a conta do lançamento (cada conta cuida do seu estoque)." if account_id.nil?

      account = @product.company.ml_accounts.find_by(id: account_id) or raise Invalid, "Conta não encontrada."
      raise Invalid, "A conta #{account.nickname} usa o estoque do ERP: lance a movimentação no ERP." unless account.lunna_stock?

      account.id
    end

    # Primeiro lançamento do produto (em qualquer razão) com estoque já cadastrado: vira "Saldo inicial" neste razão.
    def seed_opening!(key, ledger)
      return if @product.stock_movements.exists?

      v = key && @product.variations.find { |x| x["key"] == key }
      qty = (v ? v["stock"] : @product.initial_stock).to_f
      return unless qty.positive?

      cost = (v && v["cost"].presence || @product.cost_price)&.to_f
      StockMovement.create!(company: @product.company, catalog_product: @product, variation_key: key, user: @user, ml_account_id: ledger, kind: "B",
                            quantity: qty, unit_cost: cost, moved_on: Date.current, note: "Saldo inicial (estoque que já estava no cadastro)")
    end

    def num(value) = value.to_s.strip.empty? ? nil : value.to_s.tr(",", ".").to_f
  end
end
