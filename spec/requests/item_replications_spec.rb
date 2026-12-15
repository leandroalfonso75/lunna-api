require "rails_helper"

# "Replicar para outra conta" (14/12/2026): monta o rascunho do Anunciar na conta B a partir do anúncio da conta A.
# Só leitura no ML (WebMock); nada é publicado.
RSpec.describe "POST /api/items/:item_id/replicate", type: :request do
  let(:company) { create(:company) }
  let(:admin) { create(:user, :admin, company: company) }
  let!(:conta_a) { create(:ml_account, company: company, nickname: "CONTA_A", scope: "offline_access read write") }
  let!(:conta_b) { create(:ml_account, company: company, nickname: "CONTA_B", scope: "offline_access read write") }
  let(:item) do
    { id: "MLB111", title: "Presilha Estrela Kit 20 Unidades", price: 39.9, listing_type_id: "gold_pro", category_id: "MLB1234",
      catalog_product_id: "MLB999", shipping: { free_shipping: false },
      attributes: [ { id: "SELLER_SKU", value_name: "PRES-20" }, { id: "BRAND", name: "Marca", value_name: "Genérica" },
                    { id: "COLOR", name: "Cor", value_id: "52005", value_name: "Colorido" }, { id: "GTIN", value_name: "7891000100103" } ],
      sale_terms: [ { id: "WARRANTY_TYPE", value_name: "Garantia do vendedor" }, { id: "WARRANTY_TIME", value_name: "90 dias" } ],
      pictures: [ { id: "P1", secure_url: "https://http2.mlstatic.com/p1.jpg" }, { id: "P2", secure_url: "https://http2.mlstatic.com/p2.jpg" } ] }
  end

  before do
    allow(Ml::OAuth).to receive(:refresh!)
    stub_request(:get, %r{api\.mercadolibre\.com/items/MLB111(\?include_attributes=all)?\z}).to_return(status: 200, body: item.to_json)
    stub_request(:get, %r{api\.mercadolibre\.com/items/MLB111/description}).to_return(status: 200, body: { plain_text: "Kit com 20 presilhas." }.to_json)
    stub_request(:get, %r{mlstatic\.com/p\d\.jpg}).to_return(status: 200, body: "jpgbytes", headers: { "Content-Type" => "image/jpeg" })
    stub_request(:get, %r{api\.mercadolibre\.com/categories/MLB1234\z}).to_return(status: 200, body: { id: "MLB1234", name: "Presilhas", path_from_root: [ { name: "Beleza" } ], settings: { max_title_length: 60 } }.to_json)
    stub_request(:get, %r{/flex/sites/MLB/users/\d+/subscriptions/v1}).to_return(body: [].to_json)
    stub_request(:get, %r{api\.mercadolibre\.com/categories/MLB1234/attributes}).to_return(status: 200, body: [ { id: "COLOR", name: "Cor", tags: {} } ].to_json)
  end

  it "cria o produto do Lunna, guarda as fotos e monta o rascunho na conta B, sem publicar" do
    post "/api/items/MLB111/replicate", params: { account_id: conta_a.id, target_account_id: conta_b.id }, headers: auth_headers(admin), as: :json
    expect(response).to have_http_status(:created), response.body
    body = response.parsed_body
    expect(body["photos_imported"]).to eq(2)

    product = company.catalog_products.find(body["product_id"])
    expect(product).to have_attributes(source: "lunna", sku: "PRES-20", gtin: "7891000100103")
    expect(product.assets.where(kind: "foto", origin: "anuncio").count).to eq(2)

    pub = CatalogPublication.find(body["publication_id"])
    expect(pub.ml_account_id).to eq(conta_b.id)
    expect(pub.data["listings"].first).to include("title" => "Presilha Estrela Kit 20 Unidades", "price" => 39.9, "type" => "premium")
    expect(pub.data["description"]).to eq("Kit com 20 presilhas.")
    expect(pub.data["ml_attributes"].keys).to contain_exactly("BRAND", "COLOR") # SKU e EAN são da conta B
    expect(pub.data["warranty"]).to include("type" => "vendedor", "time" => 90, "unit" => "dias")
    expect(pub.data.dig("category", "id")).to eq("MLB1234")
    expect(pub.data["replicated_from"]).to include("item_id" => "MLB111", "nickname" => "CONTA_A")
    expect(pub.data["catalog_product_id"]).to eq("MLB999")
    expect(pub.status).to eq("rascunho")
    expect(a_request(:post, /api\.mercadolibre\.com/)).not_to have_been_made

    # de novo: reaproveita o produto e as fotos já guardadas
    post "/api/items/MLB111/replicate", params: { account_id: conta_a.id, target_account_id: conta_b.id }, headers: auth_headers(admin), as: :json
    expect(response.parsed_body["product_id"]).to eq(product.id)
    expect(product.assets.where(kind: "foto", origin: "anuncio").count).to eq(2)
  end

  it "usa o produto que já existe com o mesmo SKU; recusa a mesma conta" do
    existing = company.catalog_products.create!(kind: "simple", source: "erp", erp_key: "olist", erp_id: 5, name: "Presilha (ERP)", sku: "PRES-20")
    post "/api/items/MLB111/replicate", params: { account_id: conta_a.id, target_account_id: conta_b.id }, headers: auth_headers(admin), as: :json
    expect(response.parsed_body["product_id"]).to eq(existing.id)

    post "/api/items/MLB111/replicate", params: { account_id: conta_a.id, target_account_id: conta_a.id }, headers: auth_headers(admin), as: :json
    expect(response.parsed_body["errors"].join).to include("mesma do anúncio")
  end

  it "SKU próprio da conta B no rascunho vai para o anúncio (Dados desta conta)" do
    post "/api/items/MLB111/replicate", params: { account_id: conta_a.id, target_account_id: conta_b.id }, headers: auth_headers(admin), as: :json
    pub = CatalogPublication.find(response.parsed_body["publication_id"])
    patch "/api/catalog_publications/#{pub.id}", params: { data: { skus: { "_" => "PRES-20-B" } } }, headers: auth_headers(admin), as: :json
    expect(pub.reload.data["skus"]).to eq("_" => "PRES-20-B")
    expect(Catalog::Publishing::Context.new(pub.catalog_product, pub).slots.first[:sku]).to eq("PRES-20-B")
  end

  it "fotos por variação (15/12/2026): cada foto vai para a variação do mesmo SKU, só ela, na ordem do anúncio" do
    product = company.catalog_products.create!(kind: "variations", source: "lunna", name: "Stick", sku: "STICK", variation_axes: [ "Cor" ],
      variations: [ { "key" => "v1", "sku" => "STICK-01", "attrs" => { "Cor" => "Rosa" } }, { "key" => "v2", "sku" => "STICK-02", "attrs" => { "Cor" => "Oliva" } } ])
    product.assets.create!(kind: "foto", origin: "real", mime: "image/jpeg", data: "outra", variation_key: "v1", position: 1)
    com_variacoes = item.merge(attributes: [], pictures: [ { id: "P1", secure_url: "https://http2.mlstatic.com/p1.jpg" },
                                                           { id: "P2", secure_url: "https://http2.mlstatic.com/p2.jpg" },
                                                           { id: "P3", secure_url: "https://http2.mlstatic.com/p3.jpg" } ],
      variations: [ { id: 1, picture_ids: %w[P2 P1], attributes: [ { id: "SELLER_SKU", value_name: "STICK-01" } ], attribute_combinations: [ { value_name: "Rosa" } ] },
                    { id: 2, picture_ids: %w[P3], seller_custom_field: "STICK-02", attribute_combinations: [ { value_name: "Oliva" } ] } ])
    stub_request(:get, %r{api\.mercadolibre\.com/items/MLB111(\?include_attributes=all)?\z}).to_return(status: 200, body: com_variacoes.merge(attributes: [ { id: "SELLER_SKU", value_name: "STICK" } ]).to_json)

    post "/api/items/MLB111/replicate", params: { account_id: conta_a.id, target_account_id: conta_b.id }, headers: auth_headers(admin), as: :json
    expect(response).to have_http_status(:created), response.body
    pub = CatalogPublication.find(response.parsed_body["publication_id"])
    fotos = product.reload.assets.where(kind: "foto", origin: "anuncio")
    expect(fotos.where(variation_key: nil)).to be_empty # nenhuma vira foto geral
    expect(fotos.where(variation_key: "v1").order(:position).pluck(:name)).to eq([ "anuncio MLB111 foto P2", "anuncio MLB111 foto P1" ])
    expect(fotos.where(variation_key: "v2").pluck(:name)).to eq([ "anuncio MLB111 foto P3" ])
    ctx = Catalog::Publishing::Context.new(product, pub)
    expect(ctx.photos_for("v1").map(&:name)).to eq([ "anuncio MLB111 foto P2", "anuncio MLB111 foto P1" ]) # a foto antiga da variação ficou de fora
    expect(ctx.photos_for("v2").map(&:name)).to eq([ "anuncio MLB111 foto P3" ])
  end

  it "anúncio de uma variação só: as fotos vão para aquela variação do produto" do
    product = company.catalog_products.create!(kind: "variations", source: "lunna", name: "Stick", sku: "STICK", variation_axes: [ "Cor" ],
      variations: [ { "key" => "v1", "sku" => "PRES-20", "attrs" => { "Cor" => "Rosa" } }, { "key" => "v2", "sku" => "STICK-02", "attrs" => { "Cor" => "Oliva" } } ])
    post "/api/items/MLB111/replicate", params: { account_id: conta_a.id, target_account_id: conta_b.id }, headers: auth_headers(admin), as: :json
    expect(response.parsed_body["product_id"]).to eq(product.id)
    expect(product.reload.assets.where(kind: "foto", origin: "anuncio").pluck(:variation_key).uniq).to eq([ "v1" ])
  end
end
