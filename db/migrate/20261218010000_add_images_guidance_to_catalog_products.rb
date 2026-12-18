# Orientações para as imagens (18/12/2026): diretrizes do vendedor para a IA em todas as fotos e artes geradas.
class AddImagesGuidanceToCatalogProducts < ActiveRecord::Migration[8.1]
  def change
    add_column :catalog_products, :images_guidance, :text
  end
end
