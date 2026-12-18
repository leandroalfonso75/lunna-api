# Buscas reais usadas nos títulos e palavras-chave (18/12/2026): termos, de onde vieram (Mercado Livre, Google) e relevância.
class AddKeywordResearchToCatalogProducts < ActiveRecord::Migration[8.1]
  def change
    add_column :catalog_products, :keyword_research, :jsonb, null: false, default: {}
  end
end
