# Nota fiscal no ERP por carrinho (28/12/2026, pedido do dono): o ML exige uma nota por envio com todos os itens, e as
# vendas do mesmo carrinho (pack) viajam no mesmo envio. order_id = a venda principal (a de menor número); order_ids =
# todas as vendas que a nota cobre (as antigas, só a própria venda).
class AddOrderIdsToErpInvoices < ActiveRecord::Migration[8.1]
  def up
    add_column :erp_invoices, :order_ids, :jsonb, null: false, default: []
    add_index :erp_invoices, :order_ids, using: :gin
    execute "UPDATE erp_invoices SET order_ids = jsonb_build_array(order_id)"
  end

  def down
    remove_column :erp_invoices, :order_ids
  end
end
