# Baixa automática por venda (14/12/2026, pedido do dono), só em conta com custo e estoque no Lunna:
# - venda concretizada = pedido do Mercado Livre com status "paid" (pago/confirmado): vira SAÍDA no Lunna, consumindo o PEPS;
# - pedido "cancelled" depois de baixado: vira ENTRADA de estorno (com o custo PEPS atual do produto);
# - cada linha do pedido baixa uma vez só (origem + referência únicas: pedido, anúncio e SKU);
# - kit: baixa cada componente (quantidade do componente × quantidade vendida); kit de N unidades do mesmo SKU baixa N × vendida;
# - SKU que não é produto do Lunna fica de fora (aparece no log).
module Stock
  class SalesDeduction
    PAID = %w[paid].freeze
    CANCELLED = %w[cancelled].freeze

    def self.call(account, order_ids) = new(account).call(order_ids)

    def initialize(account)
      @account = account
      @company = account.company
    end

    def call(order_ids)
      return 0 unless @account.lunna_stock?

      touched = Set.new
      orders = @account.ml_orders.where(order_id: Array(order_ids)).where(status: PAID + CANCELLED).to_a
      items = MlOrderItem.where(order_id: orders.map(&:order_id)).group_by(&:order_id)
      orders.each do |order|
        Array(items[order.order_id]).each do |line|
          parts(line.sku, line.quantity.to_f).each do |product, key, qty|
            ref = "#{order.order_id}:#{line.item_id}:#{product.id}:#{key}"
            created = PAID.include?(order.status) ? sale!(order, product, key, qty, ref) : refund!(order, product, key, ref)
            touched << [ product, key ] if created
          end
        end
      end
      touched.each { |product, key| Stock::Record.refresh!(product.reload, key) }
      touched.size
    end

    private

    def sale!(order, product, key, qty, ref)
      return false if qty <= 0

      StockMovement.create!(company: @company, catalog_product: product, variation_key: key, ml_account: @account, kind: "S", quantity: qty,
                            moved_on: (order.date_closed || order.date_created || Time.current).to_date, origin: "venda", origin_ref: ref,
                            note: "Venda #{order.order_id} (Mercado Livre)")
      true
    rescue ActiveRecord::RecordNotUnique
      false
    end

    # estorno só do que foi baixado, e uma vez só
    def refund!(order, product, key, ref)
      sale = StockMovement.find_by(company: @company, origin: "venda", origin_ref: ref)
      return false unless sale

      cost = Stock::Fifo.call(product.stock_movements.for_slot(key).to_a).unit_cost
      StockMovement.create!(company: @company, catalog_product: product, variation_key: key, ml_account: @account, kind: "E", quantity: sale.quantity,
                            unit_cost: cost || 0, moved_on: Date.current, origin: "estorno", origin_ref: ref,
                            note: "Estorno: venda #{order.order_id} cancelada")
      true
    rescue ActiveRecord::RecordNotUnique
      false
    end

    # [[produto, variação, quantidade]] do SKU vendido; kits viram os componentes
    def parts(sku, qty, depth = 0)
      return [] if sku.blank? || depth > 3

      product = lunna_products.find { |p| p.sku == sku }
      if product
        return components(product.kit_components, qty, depth) if product.kind == "kit" && !product.kit_with_variations

        return product.variations.any? ? [] : [ [ product, nil, qty ] ]
      end
      lunna_products.each do |p|
        v = p.variations.find { |x| x["sku"] == sku }
        next unless v
        return components(Array(v["components"]) + Array(p.common_components), qty, depth) if v["kit"]

        return [ [ p, v["key"], qty ] ]
      end
      Rails.logger.info("[estoque Lunna] SKU #{sku} vendido não é produto do Lunna; sem baixa")
      []
    end

    def components(list, qty, depth)
      Array(list).flat_map { |c| parts(c["sku"], qty * c["quantity"].to_f, depth + 1) }
    end

    def lunna_products = @lunna_products ||= @company.catalog_products.where(source: "lunna").to_a
  end
end
