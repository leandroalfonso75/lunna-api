# Seção Vendas, abas por situação (28/12/2026, pedido do dono): conta CPF não emite NF-e e manda a venda com a
# Declaração de Conteúdo (DC-e). Tipo do documento do vendedor no ML (GET /users/me, identification.type: CPF ou CNPJ),
# lido na rodada de sincronização (Ml::Sync::Profile).
class AddDocTypeToMlAccounts < ActiveRecord::Migration[8.1]
  def change
    add_column :ml_accounts, :doc_type, :string
  end
end
