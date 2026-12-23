# Limite de contas do Mercado Livre por plano e novos limites de IA de texto (23/12/2026, decisão do dono):
# Início 1 conta e 300 gerações/mês; Crescimento até 3 contas e 1.000; Escala até 6 contas e 2.000.
class AddMlAccountsLimitToPlans < ActiveRecord::Migration[8.1]
  def up
    add_column :plans, :ml_accounts_limit, :integer, default: 1
    { "inicio" => [ 1, 300 ], "crescimento" => [ 3, 1000 ], "escala" => [ 6, 2000 ] }.each do |key, (accounts, texts)|
      execute "UPDATE plans SET ml_accounts_limit = #{accounts}, text_limit = #{texts} WHERE key = #{connection.quote(key)}"
    end
  end

  def down
    remove_column :plans, :ml_accounts_limit
  end
end
