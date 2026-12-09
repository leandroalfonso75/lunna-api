# Configurações › Promoções simplificadas (09/12/2026):
# - limites do produto valem para todas as variações e anúncios do SKU (sem marcar "aplicar aos outros" a cada vez);
# - renovar o desconto próprio quando ele vence (a rotina programa a nova escolha para o fim dele);
# - teto de desconto sobre o preço cheio (barreira além da margem);
# - limites temporários por anúncio, com data: valem até temp_until e depois voltam os de sempre.
class AddSimplePromotionOptions < ActiveRecord::Migration[8.1]
  def change
    change_table :companies, bulk: true do |t|
      t.boolean :promo_limits_follow_product, default: true, null: false
      t.boolean :promo_renew_own_discount, default: true, null: false
      t.decimal :promo_max_discount_pct, precision: 5, scale: 2
    end
    change_table :ml_promotion_settings, bulk: true do |t|
      t.string :temp_limit_mode
      t.decimal :temp_min_margin_pct, precision: 6, scale: 2
      t.decimal :temp_max_margin_pct, precision: 6, scale: 2
      t.decimal :temp_min_price, precision: 12, scale: 2
      t.decimal :temp_max_price, precision: 12, scale: 2
      t.date :temp_until
    end
  end
end
