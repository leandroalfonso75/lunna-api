# Nota de devolução pelo Olist (22/12/2026): uma emissão por devolução de venda Agência/Flex, com cada passo guardado
# para a nova tentativa continuar de onde parou (não cria outra nota).
class CreateReturnInvoiceEmissions < ActiveRecord::Migration[8.1]
  def change
    create_table :return_invoice_emissions, id: :uuid do |t|
      t.references :company, type: :uuid, null: false, foreign_key: true
      t.references :ml_account, type: :uuid, null: false, foreign_key: true
      t.references :user, type: :uuid, foreign_key: true
      t.bigint :claim_id, null: false
      t.bigint :order_id
      t.string :status, null: false, default: "processando"
      t.boolean :restock, null: false, default: true
      t.bigint :sale_invoice_id
      t.string :sale_number
      t.string :sale_serie
      t.string :sale_key
      t.string :cfop
      t.bigint :nature_id
      t.string :nature_name
      t.jsonb :items, null: false, default: []
      t.decimal :amount, precision: 12, scale: 2
      t.bigint :invoice_id
      t.string :number
      t.string :serie
      t.string :access_key
      t.string :sefaz_status
      t.string :link
      t.boolean :authorized, null: false, default: false
      t.string :stock_status
      t.text :error
      t.timestamps
    end
    add_index :return_invoice_emissions, [ :ml_account_id, :claim_id ]
  end
end
