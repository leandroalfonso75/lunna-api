require "rails_helper"

# Fotos de referência em produto com variações (18/12/2026): 6 por variação informada, até 80 no total.
RSpec.describe "fotos de referência por variação", type: :request do
  let(:company) { create(:company) }
  let(:admin) { create(:user, :admin, company: company) }
  let(:product) { company.catalog_products.create!(kind: "variations", name: "Pó facial", variation_axes: [ "Tom" ], images_plan: { "enabled" => true }) }
  let(:png) { "data:image/png;base64,iVBORw0KGgo=" }

  def add(key = nil, to: product) = post("/api/catalog_products/#{to.id}/assets", params: { data: png, name: "f.png", variation_key: key }, headers: auth_headers(admin), as: :json)
  def seed(n, key = nil) = n.times { |i| product.assets.create!(kind: "referencia", mime: "image/png", data: "#{key}#{i}", variation_key: key, position: i + 1) }
  def refs = product.assets.where(kind: "referencia").reorder(nil).group(:variation_key).count
  def vars(*tons) = tons.map { |t| { attrs: { Tom: t } } }

  it "limite: 12 sem variações; 6 por variação; nunca mais de 80" do
    limits = { 0 => 12, 1 => 12, 3 => 18, 10 => 60, 13 => 78, 14 => 80, 20 => 80, 50 => 80 }
    expect(limits.keys.to_h { |n| [ n, product.tap { |p| p.reference_variations = n }.reference_limit ] }).to eq(limits)
    expect(company.catalog_products.new(kind: "simple", reference_variations: 10).reference_limit).to eq(12)
    expect(company.catalog_products.new(kind: "variations", reference_variations: 10).reference_limit).to eq(12) # caixa desmarcada
    patch "/api/catalog_products/#{product.id}", params: { reference_variations: 3 }, headers: auth_headers(admin), as: :json
    expect(json).to include("reference_variations" => 3, "reference_limit" => 18)
    patch "/api/catalog_products/#{product.id}", params: { reference_variations: 51 }, headers: auth_headers(admin), as: :json
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "só com a quantidade informada já recebe fotos por bloco, até 6 em cada e no total do limite" do
    product.update!(reference_variations: 3)
    seed(5, "ref:1")
    add("ref:1")
    expect(response).to have_http_status(:created)
    add("ref:1")
    expect(json["errors"].first).to include("6 fotos por variação")
    add("ref:4")
    expect(json["errors"].first).to include("não existe")
    seed(12)
    add("ref:2")
    expect(json["errors"].first).to include("18 fotos")
  end

  it "as fotos dos blocos passam para as variações na ordem; a foto de variação excluída volta para as gerais" do
    product.update!(reference_variations: 3)
    seed(2, "ref:1")
    seed(1, "ref:3")
    patch "/api/catalog_products/#{product.id}", params: { variations: vars("BR01", "BR02") }, headers: auth_headers(admin), as: :json
    a, = product.reload.variations.map { |v| v["key"] }
    expect(refs).to eq(a => 2, "ref:3" => 1)
    expect(json["assets"].map { |x| x["variation_key"] }).to match_array([ a, a, "ref:3" ])

    product.update!(variations: product.variations.drop(1), reference_variations: 0)
    expect(refs).to eq(nil => 3)
  end

  it "mover uma foto e trocar as fotos de duas variações" do
    product.update!(reference_variations: 2)
    seed(2, "ref:1")
    seed(1, "ref:2")
    seed(1)
    geral = product.assets.find_by(variation_key: nil)
    patch "/api/catalog_product_assets/#{geral.id}", params: { variation_key: "ref:2" }, headers: auth_headers(admin), as: :json
    expect(response).to have_http_status(:ok)
    expect(refs).to eq("ref:1" => 2, "ref:2" => 2)
    patch "/api/catalog_product_assets/#{geral.id}", params: { variation_key: "" }, headers: auth_headers(admin), as: :json
    post "/api/catalog_products/#{product.id}/references/swap", params: { from: "ref:1", to: "ref:2" }, headers: auth_headers(admin), as: :json
    expect(refs).to eq("ref:1" => 1, "ref:2" => 2, nil => 1)

    outra = create(:company)
    alheia = outra.catalog_products.create!(kind: "simple", name: "x").assets.create!(kind: "referencia", mime: "image/png", data: "x")
    patch "/api/catalog_product_assets/#{alheia.id}", params: { variation_key: "" }, headers: auth_headers(admin), as: :json
    expect(response).to have_http_status(:not_found)
  end

  it "o rascunho da IA recebe no máximo 12 fotos, com uma de cada variação primeiro" do
    product.update!(reference_variations: 4)
    (1..4).each { |n| seed(6, "ref:#{n}") }
    got = product.reload.draft_reference_images
    expect(got.size).to eq(12)
    expect(got.map(&:variation_key).tally.values).to eq([ 3 ] * 4)
  end

  it "com imagens diferentes por variação, não avança sem uma foto em cada uma, inclusive a acrescentada depois" do
    allow(Catalog::AiDraft).to receive(:call)
    go = lambda do |path, body = {}, verb = :post|
      public_send(verb, "/api/catalog_products/#{product.id}#{path}", params: body, headers: auth_headers(admin), as: :json)
    end
    go.("/generate")
    expect(json["errors"].first).to include("Informe quantas variações")

    product.update!(variations: vars("BR01", "BR02"))
    a, b = product.variations.map { |v| v["key"] }
    seed(1, a)
    seed(1)
    go.("/generate")
    expect(response).to have_http_status(:unprocessable_content)
    expect(json["errors"].first).to include("Falta: BR02.")
    go.("", { status: "pronto" }, :patch)
    expect(json["errors"].first).to include("BR02")
    go.("/images", { plan: { enabled: true, slots: [ { scene: "capa_ia", own: true } ] }, confirmed_images: 1 })
    expect(json["errors"].first).to include("BR02")
    expect(Catalog::AiDraft).not_to have_received(:call)

    seed(1, b)
    go.("/generate")
    expect(response).to have_http_status(:ok)
    go.("", { variations: product.reload.variations + vars("BR03") }, :patch) # salvar continua liberado
    expect(response).to have_http_status(:ok)
    go.("", { status: "pronto" }, :patch)
    expect(json["errors"].first).to include("BR03")

    product.reload.update!(images_plan: { "enabled" => false })
    go.("", { status: "pronto" }, :patch)
    expect(json).to include("status" => "pronto", "ai_brands" => a_hash_including("draft", "photos"))
  end

  it "o logotipo segue o modelo configurado" do
    expect(Ai::Platform.brands("anthropic/claude-sonnet-5", "google/gemini-3-pro-image", "anthropic/claude-sonnet-5")).to eq(%w[claude gemini])
    expect(Ai::Platform.brands("openai/gpt-x", nil)).to eq([])
  end

  it "a lista traz a capa sem carregar as fotos" do
    seed(1)
    foto = product.assets.create!(kind: "foto", mime: "image/png", data: "x", position: 9)
    get "/api/catalog_products", headers: auth_headers(admin)
    expect(json["products"].first["cover_asset_id"]).to eq(foto.id)
  end
end
