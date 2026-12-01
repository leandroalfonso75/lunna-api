# Cada chamada paga à IA das fotos do "Criar Produto com IA" (29/11/2026): conta, usuário, produto, modelo, origem da
# chave, resultado e custo real devolvido pela OpenRouter. Base para cobrar as imagens de cada conta no futuro.
class CatalogImageGeneration < ApplicationRecord
  PURPOSES = %w[cena conferencia texto titulo ordem_fotos ficha].freeze # titulo: "Sugerir títulos" do Anunciar (30/11/2026)
  STATUSES = %w[gerada aprovada descartada reprovada falhou conferida].freeze

  belongs_to :company
  belongs_to :user, optional: true
  belongs_to :catalog_product, optional: true

  validates :purpose, inclusion: { in: PURPOSES }
  validates :status, inclusion: { in: STATUSES }
  validates :key_source, inclusion: { in: %w[platform company] }
end
