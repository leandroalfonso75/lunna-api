# Anunciar (30/11/2026, pedido do dono): a promoção dos anúncios publicados segue as regras da seção Promoções
# (MlPromotionSetting de cada anúncio); a etapa própria de promoção da publicação saiu.
class RemovePromotionResultFromCatalogPublications < ActiveRecord::Migration[8.1]
  def change
    remove_column :catalog_publications, :promotion_result, :jsonb, null: false, default: {}
  end
end
