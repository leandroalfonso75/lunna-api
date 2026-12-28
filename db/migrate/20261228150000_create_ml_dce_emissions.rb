# DC-e emitida pelo Lunna (28/12/2026, pedido do dono): conta CPF/PJ não contribuinte, aba Aprovado de Vendas. Uma por
# envio (carrinho): as vendas do mesmo carrinho dividem a DC-e. order_id = a venda usada no POST
# /mlb/order/{id}/dce/emission; coverage_id = o id da cobertura fiscal devolvido pelo ML; dce_key e documents vêm de
# GET /mlb/order/{id}/dce/info (DC-e e CT-e, com os arquivos). O índice único impede emitir de novo o mesmo envio
# enquanto houver uma emissão em andamento ou emitida (a que deu erro pode ser tentada de novo).
class CreateMlDceEmissions < ActiveRecord::Migration[8.1]
  def change
    create_table :ml_dce_emissions, id: :uuid do |t|
      t.references :company, type: :uuid, null: false, foreign_key: true
      t.references :ml_account, type: :uuid, null: false, foreign_key: true
      t.references :user, type: :uuid, foreign_key: true
      t.bigint :order_id, null: false
      t.bigint :shipping_id, null: false
      t.bigint :pack_id
      t.jsonb :order_ids, null: false, default: []
      t.string :status, null: false, default: "processando"
      t.string :coverage_id
      t.string :ml_status
      t.string :dce_key
      t.jsonb :documents, null: false, default: []
      t.text :error
      t.integer :checks, null: false, default: 0
      t.datetime :requested_at
      t.datetime :emitted_at
      t.timestamps
    end
    add_index :ml_dce_emissions, %i[ml_account_id shipping_id], unique: true, where: "status IN ('processando', 'emitida')",
              name: "index_ml_dce_emissions_one_active_per_shipment"
    add_index :ml_dce_emissions, :order_ids, using: :gin
  end
end
