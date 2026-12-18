# Imagens próprias por variação (18/12/2026): posições da galeria (própria de cada variação ou em comum), variações
# incluídas e a orientação de cada uma (ex.: tom de pele da modelo). Ver Catalog::Images::VariationPlan.
class AddImagesPlanToCatalogProducts < ActiveRecord::Migration[8.1]
  def change
    add_column :catalog_products, :images_plan, :jsonb, default: {}, null: false
  end
end
