# Notas fiscais emitidas no ERP a partir das vendas (17/12/2026): uma linha por venda, para mostrar o resultado e não
# emitir duas vezes. Endereço e documento do comprador não ficam guardados (são lidos do Mercado Livre na hora).
class CreateErpInvoices < ActiveRecord::Migration[8.1]
  def change
    create_table :erp_invoices, id: :uuid do |t|
      t.references :company, type: :uuid, null: false, foreign_key: true
      t.references :ml_account, type: :uuid, null: false, foreign_key: true
      t.references :user, type: :uuid, foreign_key: true
      t.bigint :order_id, null: false
      t.string :status, null: false, default: "processando" # processando | emitida | erro
      t.string :value_mode, null: false, default: "venda"   # venda | custo | outro
      t.decimal :amount, precision: 12, scale: 2
      t.jsonb :items, null: false, default: []
      t.bigint :nature_id
      t.string :nature_name
      t.bigint :erp_order_id
      t.string :erp_order_number
      t.bigint :invoice_id
      t.integer :number
      t.integer :serie
      t.string :access_key
      t.string :sefaz_status
      t.string :link
      t.text :error
      t.timestamps
    end
    add_index :erp_invoices, [ :ml_account_id, :order_id ]
  end
end
