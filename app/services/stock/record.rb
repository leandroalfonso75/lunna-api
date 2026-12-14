# Grava um lançamento de estoque no Lunna e atualiza o produto (14/12/2026): saldo vira o estoque do produto/variação
# (usado no Anunciar) e o custo PEPS vira o custo dele (usado em margens, promoções e financeiro por Olist::UnitCost).
module Stock
  class Record
    class Invalid < StandardError; end

    def self.call(product, attrs, user: nil) = new(product, user).call(attrs)
    def self.refresh!(product, variation_key) = new(product, nil).refresh!(variation_key)

    def initialize(product, user)
      @product = product
      @user = user
    end

    def call(attrs)
      key = attrs[:variation_key].presence
      if key && @product.variations.none? { |v| v["key"] == key }
        raise Invalid, "Variação não encontrada."
      end
      raise Invalid, "Este produto tem variações: escolha a variação do lançamento." if key.nil? && @product.variations.any?

      movement = nil
      StockMovement.transaction do
        seed_opening!(key)
        movement = StockMovement.create!(company: @product.company, catalog_product: @product, variation_key: key, user: @user,
                                         kind: attrs[:kind].to_s.upcase, quantity: num(attrs[:quantity]), unit_cost: num(attrs[:unit_cost]),
                                         moved_on: attrs[:moved_on].presence || Date.current, deposit: attrs[:deposit].presence,
                                         note: attrs[:note].to_s.strip.presence)
        refresh!(key)
      end
      movement.reload
    rescue ActiveRecord::RecordInvalid => e
      raise Invalid, e.record.errors.full_messages.join(", ")
    end

    def refresh!(key)
      movements = @product.stock_movements.for_slot(key).to_a
      fifo = Stock::Fifo.call(movements)
      movements.each { |m| m.update_column(:balance_after, m.balance_after) if m.balance_after_changed? }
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

    # Primeiro lançamento de um produto que já tinha estoque/custo cadastrados: vira um "Saldo inicial" (balanço com o
    # custo do cadastro), para o PEPS partir do que já existia.
    def seed_opening!(key)
      return if @product.stock_movements.for_slot(key).exists?

      v = key && @product.variations.find { |x| x["key"] == key }
      qty = (v ? v["stock"] : @product.initial_stock).to_f
      return unless qty.positive?

      cost = (v && v["cost"].presence || @product.cost_price)&.to_f
      StockMovement.create!(company: @product.company, catalog_product: @product, variation_key: key, user: @user, kind: "B",
                            quantity: qty, unit_cost: cost, moved_on: Date.current, note: "Saldo inicial (estoque que já estava no cadastro)")
    end

    def num(value) = value.to_s.strip.empty? ? nil : value.to_s.tr(",", ".").to_f
  end
end
