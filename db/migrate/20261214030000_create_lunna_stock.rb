# Custo e estoque no Lunna (14/12/2026, pedido do dono): cada conta de marketplace escolhe de onde vêm o custo e o estoque
# — do ERP (como hoje) ou controlados no Lunna, com lançamentos de entrada, saída e balanço (campos do Olist) e PEPS.
class CreateLunnaStock < ActiveRecord::Migration[8.1]
  def change
    add_column :ml_accounts, :cost_source, :string, null: false, default: "erp"
    # "Controle de estoque único" do produto: todas as contas usam um só saldo, da origem escolhida (erp | lunna)
    add_column :catalog_products, :stock_unified, :boolean, null: false, default: false
    add_column :catalog_products, :stock_unified_source, :string

    create_table :stock_movements do |t|
      t.references :company, type: :uuid, null: false, foreign_key: true
      t.references :catalog_product, null: false, foreign_key: { on_delete: :cascade }
      t.string :variation_key
      t.string :kind, null: false # E entrada, S saída, B balanço (como no Olist)
      t.decimal :quantity, precision: 14, scale: 3, null: false
      t.decimal :unit_cost, precision: 14, scale: 4
      t.date :moved_on, null: false
      t.string :deposit
      t.text :note
      t.string :origin, null: false, default: "manual" # manual | venda | estorno (baixa automática por venda)
      t.string :origin_ref
      # razão do Lunna: a conta dona do estoque (cada conta cuida do seu); vazio = controle único do produto
      t.references :ml_account, type: :uuid, foreign_key: { on_delete: :cascade }
      t.decimal :balance_after, precision: 14, scale: 3
      t.references :user, type: :uuid, foreign_key: true
      t.timestamps
    end
    add_index :stock_movements, [ :catalog_product_id, :variation_key, :ml_account_id, :moved_on, :id ], name: "index_stock_movements_on_product_slot"
    add_index :stock_movements, [ :company_id, :origin, :origin_ref ], unique: true, where: "origin_ref IS NOT NULL", name: "index_stock_movements_on_origin"

    # contas de empresas sem ERP conectado passam a controlar custo e estoque no Lunna (as com ERP seguem no ERP)
    reversible do |dir|
      dir.up do
        execute <<~SQL
          UPDATE ml_accounts SET cost_source = 'lunna'
          WHERE NOT EXISTS (SELECT 1 FROM olist_connections oc WHERE oc.company_id = ml_accounts.company_id)
        SQL
      end
    end
  end
end
