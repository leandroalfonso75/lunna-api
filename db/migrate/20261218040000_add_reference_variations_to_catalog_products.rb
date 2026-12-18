# Quantas variações o anúncio vai ter (18/12/2026): libera 6 fotos de referência por variação antes de cadastrá-las.
class AddReferenceVariationsToCatalogProducts < ActiveRecord::Migration[8.1]
  def change
    add_column :catalog_products, :reference_variations, :integer, default: 0, null: false
  end
end
