require "rails_helper"

# Fotos com IA do "Criar Produto com IA" (29/11/2026): endpoints (a geração em si é simulada no spec do Generator).
RSpec.describe "/api/catalog_products/:id/images", type: :request do
  include ActiveJob::TestHelper

  let(:company) { create(:company) }
  let(:admin) { create(:user, :admin, company: company) }
  let(:user) { create(:user, company: company) }
  let(:product) { company.catalog_products.create!(kind: "simple", name: "Escova") }

  it "gerar: só administrador, exige foto real e enfileira em segundo plano" do
    post "/api/catalog_products/#{product.id}/images", params: { scenes: %w[uso] }, headers: auth_headers(user), as: :json
    expect(response).to have_http_status(:forbidden)

    post "/api/catalog_products/#{product.id}/images", params: { scenes: %w[uso] }, headers: auth_headers(admin), as: :json
    expect(json["errors"].first).to include("foto real")

    product.assets.create!(kind: "referencia", mime: "image/png", data: "x", position: 1)
    expect do
      post "/api/catalog_products/#{product.id}/images", params: { white: true, scenes: %w[uso], variation_keys: [ "" ] }, headers: auth_headers(admin), as: :json
    end.to have_enqueued_job(Catalog::GenerateImagesJob).with(product.id, admin.id, { "white" => true, "scenes" => [ "uso" ], "variation_keys" => [ nil ] })
    expect(response).to have_http_status(:accepted)
    expect(json["images_info"]).to include("daily_limit" => 60, "job" => a_hash_including("state" => "queued"))
  end

  it "aprovar, reprovar e ordenar as fotos; a aprovação vai para o registro da geração" do
    a = product.assets.create!(kind: "foto", origin: "ia", review_status: "pendente", scene: "uso", mime: "image/png", data: "x", position: 1)
    b = product.assets.create!(kind: "foto", origin: "recorte", review_status: "pendente", scene: "capa", mime: "image/png", data: "y", position: 2)
    gen = CatalogImageGeneration.create!(company: company, catalog_product: product, asset_id: a.id, purpose: "cena", scene: "uso",
                                         model: "m", key_source: "platform", status: "gerada", cost_usd: 0.14)

    post "/api/catalog_product_assets/#{a.id}/review", params: { status: "aprovada" }, headers: auth_headers(admin), as: :json
    expect(a.reload.review_status).to eq("aprovada")
    expect(gen.reload.status).to eq("aprovada")
    expect(json["assets"].find { |x| x["id"] == a.id }).to include("origin" => "ia", "scene_label" => "Em uso")

    post "/api/catalog_product_assets/#{a.id}/review", params: { status: "reprovada" }, headers: auth_headers(admin), as: :json
    expect(gen.reload.status).to eq("descartada")

    post "/api/catalog_products/#{product.id}/images/order", params: { ids: [ b.id, a.id ] }, headers: auth_headers(admin), as: :json
    expect([ b.reload.position, a.reload.position ]).to eq([ 1, 2 ])
  end

  it "foto real de uma variação entra como referência daquela variação" do
    png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
    post "/api/catalog_products/#{product.id}/assets", params: { data: "data:image/png;base64,#{png}", name: "tom.png", variation_key: "v1" },
                                                        headers: auth_headers(admin), as: :json
    expect(response).to have_http_status(:created)
    expect(product.assets.last).to have_attributes(kind: "referencia", variation_key: "v1", origin: "real")
  end
end
