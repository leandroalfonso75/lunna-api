# Estoque do Lunna no anúncio do Mercado Livre (17/12/2026): liga/desliga por conta e o histórico de cada atualização.
class CreateMlStockSyncs < ActiveRecord::Migration[8.1]
  def change
    add_column :ml_accounts, :stock_sync_enabled, :boolean, null: false, default: false

    create_table :ml_stock_syncs, id: :uuid do |t|
      t.references :ml_account, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.string :item_id, null: false
      t.bigint :variation_id
      t.string :sku
      t.integer :before
      t.integer :after, null: false
      t.string :reason
      t.boolean :ok, null: false, default: false
      t.string :error
      t.datetime :created_at, null: false
    end
    add_index :ml_stock_syncs, [ :ml_account_id, :created_at ]
  end
end
