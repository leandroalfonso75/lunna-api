# Envios ao Full registrados no Lunna (26/12/2026, pedido do dono): o que já foi mandado ao Full e ainda não chegou
# ("a caminho") entra no cálculo do "Montar envio Full". A API pública do ML não lista os envios (inbounds) do vendedor;
# a chegada é conferida pelas operações de estoque do Full (INBOUND_RECEPTION). expected_at: entrada prevista (informada ao
# importar o PDF do envio do ML).
class CreateMlFullInbounds < ActiveRecord::Migration[8.1]
  def change
    create_table :ml_full_inbounds, id: :uuid do |t|
      t.references :ml_account, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.references :user, type: :uuid, foreign_key: { on_delete: :nullify }
      t.string :reference
      t.string :status, null: false, default: "a_caminho"
      t.datetime :sent_at, null: false
      t.date :expected_at
      t.jsonb :lines, null: false, default: []
      t.datetime :checked_at
      t.datetime :closed_at
      t.timestamps
    end
    add_index :ml_full_inbounds, %i[ml_account_id status]
  end
end
