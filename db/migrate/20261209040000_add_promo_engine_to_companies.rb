# Regra de escolha das promoções (09/12/2026): "atual" (a de sempre) ou "nova" (alvo pelo lucro em reais, empate pelo
# menor preço, sem trava de lucro; troca antes do fim só se baixar o preço). Começa em "atual" em todas as empresas.
class AddPromoEngineToCompanies < ActiveRecord::Migration[8.1]
  def change
    add_column :companies, :promo_engine, :string, default: "atual", null: false
  end
end
