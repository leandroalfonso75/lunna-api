# Rebate da tarifa de venda (27/12/2026, pedido do dono): em ofertas com parte do Mercado Livre ("funding_mode
# sale_fee"), o ML desconta a parte dele da comissão. A tarifa da venda (ml_order_items.sale_fee) já vem líquida; aqui
# ficam a tarifa cheia e o rebate do pedido, lidos de /billing/integration/group/ML/order/details, para o card "Ganhos
# com Rebate" de Vendas. fee_rebate_checked_at: última tentativa (pedido que o faturamento ainda não traz).
class AddSaleFeeRebateToMlOrders < ActiveRecord::Migration[8.1]
  def change
    add_column :ml_orders, :sale_fee_gross, :decimal, precision: 12, scale: 2
    add_column :ml_orders, :sale_fee_rebate, :decimal, precision: 12, scale: 2
    add_column :ml_orders, :fee_rebate_synced_at, :datetime
    add_column :ml_orders, :fee_rebate_checked_at, :datetime
  end
end
