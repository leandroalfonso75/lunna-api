# Registro mínimo das contas excluídas pelo próprio cliente (08/12/2026): quem, quando e o documento, para o
# administrador do Lunna saber que a conta existiu e evitar teste grátis repetido com o mesmo CPF/CNPJ.
# Nenhum dado de negócio fica guardado.
class CreateAccountDeletions < ActiveRecord::Migration[8.1]
  def change
    create_table :account_deletions do |t|
      t.uuid :company_id, null: false
      t.string :company_name, null: false
      t.string :document
      t.string :owner_email
      t.string :subscription_status
      t.integer :users_count
      t.datetime :deleted_at, null: false
      t.timestamps
    end
    add_index :account_deletions, :document
  end
end
