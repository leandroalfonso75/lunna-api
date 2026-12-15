require "rails_helper"

# Fotos por link assinado (15/12/2026): sem login, só com o link da própria foto, válido por 12 h.
RSpec.describe "GET /api/asset_img/:token", type: :request do
  let(:product) { create(:company).catalog_products.create!(kind: "simple", source: "lunna", name: "Stick") }
  let(:asset) { product.assets.create!(kind: "foto", origin: "real", mime: "image/jpeg", data: "jpgbytes", position: 1) }

  it "entrega a foto com cache; link alterado, de outra foto ou vencido não entrega" do
    get AssetImagesController.path_for(asset.id)
    expect(response).to have_http_status(:ok)
    expect(response.body).to eq("jpgbytes")
    expect(response.headers["Cache-Control"]).to include("max-age=43200")

    get "/api/asset_img/#{AssetImagesController.token_for(asset.id)}x"
    expect(response).to have_http_status(:not_found)

    token = AssetImagesController.token_for(asset.id)
    travel 13.hours do
      get "/api/asset_img/#{token}"
      expect(response).to have_http_status(:not_found)
    end
  end
end
