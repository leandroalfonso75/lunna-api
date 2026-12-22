# Estoque do ERP no anúncio do Mercado Livre (22/12/2026): contas sem integração do Olist (o Olist só atualiza a conta
# ligada a ele) passam a receber do Lunna o disponível do ERP. Desligado por padrão; reativar anúncios pausados por falta
# de estoque também é opção à parte, desligada.
class AddErpOptionsToStockSync < ActiveRecord::Migration[8.1]
  def change
    add_column :ml_accounts, :stock_sync_erp, :boolean, default: false, null: false
    add_column :ml_accounts, :stock_sync_reactivate, :boolean, default: false, null: false
  end
end
