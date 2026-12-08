# Quem excluiu a conta: o próprio usuário principal ou o administrador do Lunna (painel).
class AddDeletedByToAccountDeletions < ActiveRecord::Migration[8.1]
  def change
    add_column :account_deletions, :deleted_by_email, :string
    add_column :account_deletions, :deleted_by_platform, :boolean, null: false, default: false
  end
end
