require "rails_helper"

# Imagens próprias por variação (18/12/2026): total e custo antes, e só gera o número confirmado.
RSpec.describe "/api/catalog_products/:id/images (plano por variação)", type: :request do
  include ActiveJob::TestHelper

  let(:company) { create(:company) }
  let(:admin) { create(:user, :admin, company: company) }
  let(:user) { create(:user, company: company) }
  let(:product) do
    company.catalog_products.create!(kind: "variations", name: "Pó", variation_axes: [ "Tom" ],
                                     variations: %w[a b].map { |k| { "key" => k, "sku" => k, "attrs" => { "Tom" => k.upcase } } })
  end
  let(:plan) { { slots: [ { scene: "capa_ia", own: true }, { scene: "modelo", own: true }, { scene: "ambiente", own: false } ], notes: { a: "pele clara" } } }

  before do
    allow(Fx::UsdBrl).to receive(:rate).and_return(5.0)
    product.assets.create!(kind: "referencia", mime: "image/png", data: "x", variation_key: "a", position: 1)
  end

  def call(path, body, who: admin) = post("/api/catalog_products/#{product.id}/images#{path}", params: body, headers: auth_headers(who), as: :json)

  it "estima, guarda o plano e aponta variação sem foto; quem não pode alterar não usa" do
    call("/estimate", { plan: plan }, who: user)
    expect(response).to have_http_status(:forbidden)

    call("/estimate", { plan: plan })
    expect(response).to have_http_status(:ok)
    expect(json).to include("own" => 2, "common" => 1, "variations" => 1, "total" => 3, "done" => 0, "without_photo" => [ "B" ])
    expect(json["estimate"]).to include("images" => 3, "remaining_today" => 60)
    expect(json["estimate"]["cost_brl"]).to be > 0
    expect(product.reload.images_plan["notes"]).to eq("a" => "pele clara")

    call("/estimate", { plan: plan, sample_key: "a" })
    expect(json["estimate"]["images"]).to eq(2)
    call("/estimate", { images: 8, arts: 2 })
    expect(json["estimate"]["images"]).to eq(8)
  end

  it "só enfileira com o total confirmado" do
    expect { call("", { plan: plan }) }.not_to have_enqueued_job(Catalog::GenerateImagesJob)
    expect(json["errors"].first).to include("3 imagens")
    expect { call("", { plan: plan, confirmed_images: 3 }) }.to have_enqueued_job(Catalog::GenerateImagesJob).with(product.id, admin.id, { "plan" => true })
    expect(response).to have_http_status(:accepted)
    expect(json["images_info"]["plan"]["slots"].size).to eq(3)
  end

  it "sem foto de nenhuma variação, explica" do
    product.assets.destroy_all
    call("", { plan: plan, confirmed_images: 1 })
    expect(json["errors"].first).to include("foto real")
  end
end
