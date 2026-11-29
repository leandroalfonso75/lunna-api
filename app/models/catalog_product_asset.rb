# Imagem de um produto do Lunna: referência anexada pelo usuário ou foto do produto/variação. Bytes no banco.
class CatalogProductAsset < ApplicationRecord
  MAX_BYTES = 8.megabytes

  belongs_to :catalog_product

  # recorte: o produto (ou componente do kit) recortado da foto real; fundo: o cenário das artes. Internos: as artes
  # com texto são redesenhadas a partir deles quando o usuário edita o texto.
  validates :kind, inclusion: { in: %w[referencia foto recorte fundo] }
  validates :mime, inclusion: { in: %w[image/png image/jpeg image/webp] }

  def data_url = "data:#{mime};base64,#{Base64.strict_encode64(data)}"
end
