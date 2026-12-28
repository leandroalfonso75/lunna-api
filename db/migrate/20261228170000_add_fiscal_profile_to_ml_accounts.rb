# Perfil fiscal da conta (28/12/2026, pedido do dono): a DC-e vale só para vendedor Pessoa Física e PJ não contribuinte
# (developers.mercadolivre.com.br/pt_br/integracao-dce). O ML não diz se a PJ é contribuinte: o Lunna guarda se o
# perfil no ML tem Inscrição Estadual (company.state_tax_id, para orientar) e o perfil escolhido em Configurações >
# Contas. fiscal_profile nulo = automático (CPF → pf; CNPJ → pj_contribuinte).
class AddFiscalProfileToMlAccounts < ActiveRecord::Migration[8.1]
  def change
    add_column :ml_accounts, :fiscal_profile, :string
    add_column :ml_accounts, :state_tax_id_present, :boolean
  end
end
