# Fotos do produto por link assinado (15/12/2026): a tela do Anunciar mostra centenas de miniaturas (ex.: 50 variações
# com fotos próprias). Buscar cada uma com o token de login exigia uma consulta prévia do navegador (CORS) por foto e
# estourava o limite de pedidos por segundo — os outros botões da tela (salvar, planilha, títulos) ficavam sem resposta.
# Com o link assinado (válido por 12 h, só para aquela foto), a imagem vem direto num <img>, com cache do navegador e
# carregamento só quando aparece na tela.
class AssetImagesController < ActionController::API
  TTL = 12.hours

  def self.token_for(asset_id) = verifier.generate(asset_id.to_i, expires_in: TTL, purpose: :asset_img)
  def self.path_for(asset_id) = "/api/asset_img/#{token_for(asset_id)}"
  def self.verifier = @verifier ||= ActiveSupport::MessageVerifier.new(Rails.application.key_generator.generate_key("catalog_asset_img"), url_safe: true)

  def show
    id = self.class.verifier.verified(params[:token].to_s, purpose: :asset_img)
    return head :not_found unless id

    asset = CatalogProductAsset.find_by(id: id)
    return head :not_found unless asset

    response.headers["Cache-Control"] = "private, max-age=#{TTL.to_i}"
    send_data asset.data, type: asset.mime, disposition: "inline"
  end
end
