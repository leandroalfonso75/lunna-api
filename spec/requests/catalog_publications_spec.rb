require "rails_helper"

# "Anunciar / Publicar" (30/11/2026): rascunho, conferência, categoria, planilha, títulos, validação e publicar.
# Nada vai ao Mercado Livre de verdade: as chamadas são simuladas (WebMock) e o spec confere que POST /items não sai.
RSpec.describe "/api/catalog_publications", type: :request do
  include ActiveJob::TestHelper

  let(:company) { create(:company) }
  let(:admin) { create(:user, :admin, company: company) }
  let(:member) { create(:user, company: company) }
  let!(:account) { create(:ml_account, company: company, scope: "offline_access read write") }
  let(:ean_a) { ean13("789100000001") }
  let(:ean_b) { ean13("789100000002") }
  let(:product) do
    company.catalog_products.create!(
      kind: "variations", name: "Secador Turbo", brand: "Marca X", model: "T100", price: 199.9, cost_price: 60, sku: "SEC",
      titles: [ "Secador de Cabelo Turbo 2000W Marca X com Difusor" ], description: "APRESENTAÇÃO\nSecador potente.",
      technical_sheet: [ { "name" => "Potência", "value" => "2000 W" } ], package_width: 20, package_height: 12, package_length: 30,
      weight_gross: 0.8, warranty: "12 meses de garantia de fábrica", variation_axes: [ "Voltagem" ],
      variations: [ { "key" => "v127", "attrs" => { "Voltagem" => "127V" }, "sku" => "SEC-127", "gtin" => ean_a, "stock" => 5 },
                    { "key" => "v220", "attrs" => { "Voltagem" => "220V" }, "sku" => "SEC-220", "gtin" => ean_b, "stock" => 3 } ]
    )
  end

  before { stub_request(:get, %r{/flex/sites/MLB/users/\d+/subscriptions/v1}).to_return(body: [ { mode: "FLEX", status: "in" } ].to_json) }

  def photo!(variation_key = nil, status: "aprovada")
    product.assets.create!(kind: "foto", origin: "recorte", review_status: status, mime: "image/png", data: "png", variation_key: variation_key,
                           position: product.assets.count + 1)
  end

  def open_draft(user = admin)
    get "/api/catalog_products/#{product.id}/publication", params: { channel: "mercado_livre" }, headers: auth_headers(user)
    json
  end

  def category_attrs
    [ { "id" => "BRAND", "name" => "Marca", "tags" => { "required" => true } },
      { "id" => "MODEL", "name" => "Modelo", "tags" => { "required" => true } },
      { "id" => "VOLTAGE", "name" => "Voltagem", "tags" => { "allow_variations" => true } },
      { "id" => "POWER", "name" => "Potência", "tags" => {} },
      { "id" => "HAIR_TYPE", "name" => "Tipo de cabelo", "tags" => { "required" => true }, "values" => [ { "id" => "1", "name" => "Todos" } ] },
      { "id" => "ANVISA_REGISTRATION_NUMBER", "name" => "Registro Anvisa", "tags" => {} } ]
  end

  def stub_category
    stub_request(:get, "https://api.mercadolibre.com/categories/MLB5412")
      .to_return(body: { id: "MLB5412", name: "Secadores de Cabelo", path_from_root: [ { name: "Beleza" }, { name: "Secadores de Cabelo" } ],
                         settings: { max_title_length: 60, listing_allowed: true, catalog_domain: "MLB-HAIR_DRYERS" } }.to_json)
    stub_request(:get, "https://api.mercadolibre.com/categories/MLB5412/attributes").to_return(body: category_attrs.to_json)
  end

  it "abre o rascunho com o que o produto já tem; membro só lê" do
    body = open_draft
    pub = body["publication"]
    expect(pub["status"]).to eq("rascunho")
    expect(pub["data"]["listings"].size).to eq(1)
    expect(pub["data"]["listings"][0]).to include("title" => "Secador de Cabelo Turbo 2000W Marca X com Difusor", "price" => 199.9, "type" => "classico",
                                                  "eans" => { "v127" => ean_a, "v220" => ean_b })
    expect(pub["data"]["warranty"]).to eq("type" => "fabrica", "time" => 12, "unit" => "meses")
    expect(pub["data"]["package"]).to include("width" => 20, "height" => 12, "length" => 30, "weight" => 0.8)
    expect(pub["data"]["shipping"]).to include("free" => true)
    expect(pub["data"]["variation_attributes"]).to eq("Voltagem" => "VOLTAGE")
    expect(pub["data"]).to include("quantity_set" => false, "promotion" => a_hash_including("mode" => "margin", "min_margin_pct" => nil, "no_automation" => false))
    expect(pub["data"]).not_to have_key("notes")
    expect(body["context"]["company"]).to include("min_margin_pct" => 9.0)
    expect(body["context"]["slots"].map { |s| [ s["name"], s["stock"] ] }).to eq([ [ "127V", 5.0 ], [ "220V", 3.0 ] ])
    expect(body["context"]["channels"]).to eq([ { "key" => "mercado_livre", "name" => "Mercado Livre", "connected" => true,
                                                  "accounts" => [ { "id" => account.id, "nickname" => "LOJA TESTE", "status" => "active", "can_write" => true } ] } ])
    # abrir de novo devolve o mesmo rascunho
    expect(open_draft["publication"]["id"]).to eq(pub["id"])

    expect(open_draft(member)["publication"]["id"]).to eq(pub["id"])
    patch "/api/catalog_publications/#{pub['id']}", params: { data: { notes: "x" } }, headers: auth_headers(member), as: :json
    expect(response).to have_http_status(:forbidden)
  end

  it "conferência: títulos, EAN, descrição, embalagem, promoção, fotos e categoria" do
    pub = open_draft["publication"]
    listings = [
      { key: "a", title: "T" * 61, price: 100, type: "classico", eans: { v127: ean_a, v220: ean_b } },
      { key: "b", title: "Secador Turbo Marca X", price: 0, type: "premium", eans: { v127: "7891234567890", v220: ean_a } },
      { key: "c", title: "secador turbo, marca x!", price: 90, type: "premium", eans: { v127: ean_b, v220: ean_b } }
    ]
    patch "/api/catalog_publications/#{pub['id']}", headers: auth_headers(admin), as: :json, params: { data: {
      listings: listings, description: "Veja em www.loja.com.br ou (11) 99999-8888 😀",
      package: { width: 20, height: 12, length: 30, weight: 0.8, extra: true, final: { width: 25 } },
      promotion: { mode: "margin", min_margin_pct: 20, max_margin_pct: 10 }
    } }
    msgs = json["publication"]["checks"]["pending"].map { |c| c["message"] }
    expect(json["publication"]["checks"]["ok"]).to be(false)
    expect(msgs).to include("Escolha a categoria do Mercado Livre.", "Anúncio 1: título com 61 caracteres (máximo 60).",
                            "Anúncio 2: informe o preço.", "Anúncio 2, 127V: EAN 7891234567890 inválido (dígito verificador não confere).",
                            "Anúncio 2, 220V: EAN #{ean_a} já usado em outra variação de outro anúncio.",
                            "Anúncio 3: título igual ao do anúncio 2 (o Mercado Livre inativa anúncios duplicados).",
                            "Anúncio 3, 220V: EAN #{ean_b} repetido em outra variação deste anúncio.",
                            "A descrição tem link ou endereço de site (o Mercado Livre não permite).",
                            "A descrição parece ter telefone (o Mercado Livre não permite contatos).", "A descrição tem emojis (use texto simples).",
                            "Com caixa/proteção extra, informe as medidas e o peso finais do pacote.", "A margem máxima precisa ser maior ou igual à mínima.",
                            "Variação 127V: nenhuma foto para publicar (ao menos a capa).")
  end

  it "categoria: lê os campos no ML, liga a variação ao campo do ML e cobra os obrigatórios" do
    PlatformSetting.current.update!(openrouter_api_key: nil) # sem IA: a ficha não é preenchida pela IA aqui
    pub = open_draft["publication"]
    stub_category
    post "/api/catalog_publications/#{pub['id']}/category", params: { category_id: "MLB5412" }, headers: auth_headers(admin), as: :json
    data = json["publication"]["data"]
    expect(data["category"]).to include("id" => "MLB5412", "path" => "Beleza › Secadores de Cabelo", "max_title_length" => 60)
    expect(data["variation_attributes"]).to eq("Voltagem" => "VOLTAGE")
    pending_msgs = json["publication"]["checks"]["pending"].map { |c| c["message"] }
    expect(pending_msgs).to include("Preencha \"Tipo de cabelo\" (obrigatório na categoria).", "Informe o registro/notificação na Anvisa ou marque \"não se aplica\".")
    expect(pending_msgs.grep(/Marca|Modelo/)).to be_empty # vêm do produto
  end

  it "sugerir categorias usa o preditor do ML (só leitura)" do
    pub = open_draft["publication"]
    stub_request(:get, %r{/sites/MLB/domain_discovery/search}).to_return(body: [ { domain_id: "MLB-HAIR_DRYERS", domain_name: "Secadores", category_id: "MLB5412", category_name: "Secadores de Cabelo" } ].to_json)
    stub_request(:get, "https://api.mercadolibre.com/categories/MLB5412")
      .to_return(body: { id: "MLB5412", path_from_root: [ { name: "Beleza e Cuidado Pessoal" }, { name: "Secadores de Cabelo" } ] }.to_json)
    get "/api/catalog_publications/#{pub['id']}/categories", params: { q: "secador" }, headers: auth_headers(admin)
    expect(json["categories"]).to eq([ { "id" => "MLB5412", "name" => "Secadores de Cabelo", "domain_id" => "MLB-HAIR_DRYERS", "domain_name" => "Secadores",
                                         "source" => "mercado_livre", "path" => "Beleza e Cuidado Pessoal › Secadores de Cabelo" } ])
  end

  it "planilha: baixa o modelo preenchido (uma linha por anúncio × variação) e a prévia do upload aponta os erros por linha" do
    pub = open_draft["publication"]
    get "/api/catalog_publications/#{pub['id']}/sheet", params: { quantity: 2 }, headers: auth_headers(admin)
    expect(response.media_type).to eq("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")
    rows = Catalog::Xlsx.read(response.body)
    expect(rows[0]).to eq(Catalog::Publishing::Sheet::HEADERS)
    expect(rows[1..].map { |r| r.values_at(0, 4, 5, 7) }).to eq([ [ "1", "127V", "SEC-127", ean_a ], [ "1", "220V", "SEC-220", ean_b ],
                                                                [ "2", "127V", "SEC-127", "" ], [ "2", "220V", "SEC-220", "" ] ])

    upload = Catalog::Xlsx.write([ { name: "Anúncios", header: true, rows: [
      Catalog::Publishing::Sheet::HEADERS,
      [ 1, "Secador Turbo Marca X 2000W", "189,90", "Premium", "127V", "SEC-127", "B-127", ean_a ],
      [ 1, "", "", "", "220V", "SEC-220", "", ean_b ],
      [ 2, "Secador de Cabelo Marca X Turbo com Difusor Profissional Para Salão", 150, "Clássico", "127V", "SEC-127", "B-127", "7891234567890" ],
      [ 2, "", "", "Ouro", "220V", "SEC-999", "", ean_b ]
    ] } ])
    post "/api/catalog_publications/#{pub['id']}/sheet", params: { data: "data:application/octet-stream;base64,#{Base64.strict_encode64(upload)}" }, headers: auth_headers(admin), as: :json
    expect(json["listings"][0]).to include("title" => "Secador Turbo Marca X 2000W", "price" => 189.9, "type" => "premium", "eans" => { "v127" => ean_a, "v220" => ean_b })
    errs = json["rows"].to_h { |r| [ r["line"], r["errors"] ] }
    expect(json["skus"]).to eq("v127" => "B-127") # SKU nesta conta (15/12/2026)
    expect(errs[2]).to eq([])
    expect(errs[3]).to eq([])
    expect(errs[4]).to include("EAN inválido (dígito verificador)", a_string_matching(/Título com \d+ caracteres/))
    expect(errs[5]).to include("SKU SEC-999 não é de nenhuma variação do produto", "Tipo de anúncio deve ser Clássico ou Premium")
    expect(json["errors"]).to be >= 4
    expect(CatalogPublication.find(pub["id"]).data["listings"].size).to eq(1) # a prévia não grava
  end

  it "conferir no ML usa só o validador (POST /items/validate) e traduz as recusas; nada é criado" do
    pub = open_draft["publication"]
    CatalogPublication.find(pub["id"]).update!(data: CatalogPublication.find(pub["id"]).data.merge("category" => { "id" => "MLB5412", "attributes" => [] }))
    stub_request(:get, "https://api.mercadolibre.com/users/#{account.seller_id}").to_return(body: { tags: [ "user_product_seller" ] }.to_json)
    validate = stub_request(:post, "https://api.mercadolibre.com/items/validate").to_return(
      status: 400, body: { message: "Validation error", cause: [
        { type: "error", code: "item.attributes.missing_required", message: "The attributes [HAIR_TYPE] are required" },
        { type: "error", code: "item.listing_type_id.requiresPictures", message: "Item pictures are mandatory" },
        { type: "warning", code: "x", message: "Mandatory free shipping added" }
      ] }.to_json)
    stub_request(:get, %r{/sites/MLB/listing_prices}).to_return(body: { sale_fee_amount: 25.0 }.to_json)
    stub_request(:get, %r{/shipping_options/free}).to_return(body: { coverage: { all_country: { list_cost: 20.0 } } }.to_json)
    post "/api/catalog_publications/#{pub['id']}/validate", headers: auth_headers(admin), as: :json
    expect(validate).to have_been_requested.twice # um item por variação (User Products)
    listing = json["listings"][0]
    expect(json["model"]).to eq("user_products")
    expect(listing["errors"]).to eq([ "127V: Falta preencher um campo obrigatório da categoria: HAIR_TYPE.", "220V: Falta preencher um campo obrigatório da categoria: HAIR_TYPE." ])
    expect(listing["warnings"]).to include("127V: O Mercado Livre põe frete grátis neste anúncio (obrigatório nesta faixa de preço).")
    # margem no preço cheio: 199,90 − 60 custo − 25 tarifa − 20 frete − impostos e fixas da empresa
    expect(listing["margin"]).to include("mode" => "margin", "min_margin_pct" => 9.0)
    expect(listing["margin"]["margin_pct"]).to be_a(Numeric)
    expect(WebMock).not_to have_requested(:post, "https://api.mercadolibre.com/items")
  end

  it "publicar: só com confirmação, sem pendências e uma vez só; enfileira a publicação" do
    PlatformSetting.current.update!(openrouter_api_key: nil) # sem IA: a ficha não é preenchida pela IA aqui
    photo!
    pub_id = open_draft["publication"]["id"]
    post "/api/catalog_publications/#{pub_id}/publish", headers: auth_headers(admin), as: :json
    expect(json["errors"].first).to include("Confirmação obrigatória")

    post "/api/catalog_publications/#{pub_id}/publish", params: { confirm: true }, headers: auth_headers(admin), as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(json["checks"]["pending"].map { |c| c["message"] }).to include("Escolha a categoria do Mercado Livre.")

    stub_category
    post "/api/catalog_publications/#{pub_id}/category", params: { category_id: "MLB5412" }, headers: auth_headers(admin), as: :json
    patch "/api/catalog_publications/#{pub_id}", headers: auth_headers(admin), as: :json,
          params: { data: { ml_attributes: { HAIR_TYPE: { value_id: "1", value_name: "Todos" } }, regulatory: { anvisa_na: true } } }
    expect(json["publication"]["checks"]).to include("ok" => true)

    expect do
      post "/api/catalog_publications/#{pub_id}/publish", params: { confirm: true }, headers: auth_headers(admin), as: :json
    end.to have_enqueued_job(Catalog::PublishJob).with(pub_id)
    expect(response).to have_http_status(:accepted)
    expect(json["publication"]["status"]).to eq("publicando")

    post "/api/catalog_publications/#{pub_id}/publish", params: { confirm: true }, headers: auth_headers(admin), as: :json
    expect(json["errors"]).to eq([ "A publicação já está em andamento." ])
    patch "/api/catalog_publications/#{pub_id}", params: { data: { notes: "x" } }, headers: auth_headers(admin), as: :json
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "sugerir títulos: só os vazios, dentro do limite e diferentes; registra o custo como chamada paga" do
    stub_env("LUNNA_PLATFORM_OPENROUTER_KEY" => "plat-key")
    pub = open_draft["publication"]
    patch "/api/catalog_publications/#{pub['id']}", headers: auth_headers(admin), as: :json, params: { data: { listings: [
      { key: "a", title: "Secador de Cabelo Turbo 2000W Marca X com Difusor", price: 199.9, eans: { v127: ean_a, v220: ean_b } },
      { key: "b", title: "", price: 199.9 }, { key: "c", title: "", price: 199.9 }
    ] } }
    replies = [
      { titles: [ { title: "Secador Marca X T100 Turbo 2000W para Cabelos Lisos e Cacheados Rápido" }, { title: "secador de cabelo turbo 2000w marca x com difusor" },
                  { title: "Secador Turbo Marca X T100 220V 2000W Secagem Rápida Cabelos" }, { title: "Secador Turbo Marca X T100 2000W Secagem Rápida" } ], complementos: [ "Cabelos", "Bivolt" ] },
      { titles: [ { title: "Secador de Cabelo Potente Marca X T100 2000W com Difusor" } ] }
    ]
    or_stub = stub_request(:post, "https://openrouter.ai/api/v1/chat/completions").to_return(
      *replies.map { |r| { body: { choices: [ { message: { content: r.to_json } } ], usage: { cost: 0.004 } }.to_json } }
    )
    post "/api/catalog_publications/#{pub['id']}/titles", params: { only_empty: true }, headers: auth_headers(admin), as: :json
    expect(or_stub).to have_been_requested.twice
    expect(or_stub.with { |r| JSON.parse(r.body)["reasoning"] == { "enabled" => false } }).to have_been_requested.twice # sem isso a resposta vinha cortada
    # o curto (47) é completado com termos confirmados até a faixa de 55 a 60
    expect(json["titles"]).to eq("b" => "Secador Turbo Marca X T100 2000W Secagem Rápida Cabelos", "c" => "Secador de Cabelo Potente Marca X T100 2000W com Difusor")
    expect(json["titles"].values.map(&:size)).to all(be_between(55, 60))
    expect(json["rejected"].map { |r| r["reason"] }).to include(a_string_matching(/caracteres/))
    expect(json["titles"].values.join).not_to include("220V") # valor de uma variação: tirado pelo código
    expect(json["warnings"]).to be_empty
    gens = CatalogImageGeneration.where(company: company, purpose: "titulo")
    expect(gens.count).to eq(2)
    expect(gens.sum(:cost_usd).to_f).to be_within(0.0001).of(0.008)
  end

  it "sugerir títulos: resposta cortada ou curta nunca deixa a tela vazia; usa o melhor que houver, com aviso (18/12/2026)" do
    stub_env("LUNNA_PLATFORM_OPENROUTER_KEY" => "plat-key")
    pub = open_draft["publication"]
    patch "/api/catalog_publications/#{pub['id']}", headers: auth_headers(admin), as: :json, params: { data: { listings: [ { key: "a", title: "", price: 199.9 } ] } }
    stub_request(:post, "https://openrouter.ai/api/v1/chat/completions").to_return(
      { body: { choices: [ { finish_reason: "length", message: { content: "" } } ], usage: { cost: 0.01 } }.to_json },
      { body: { choices: [ { message: { content: { titles: [ { title: "Secador Turbo Marca X T100 2000W Rápido" } ] }.to_json } } ], usage: { cost: 0.01 } }.to_json }
    )
    post "/api/catalog_publications/#{pub['id']}/titles", headers: auth_headers(admin), as: :json
    expect(response).to have_http_status(:ok)
    expect(json["titles"]["a"]).to be_present
    expect(json["warnings"].join).to include("fora da faixa de 55 a 60")
  end

  describe "estoque informado na tela do Anunciar (14/12/2026)" do
    it "grava o estoque da variação do Lunna, tira a pendência e não muda o que vem do ERP" do
      product.update!(variations: product.variations.map { |v| v.merge("stock" => 0) })
      post "/api/catalog_products/#{product.id}/publication", params: { channel: "mercado_livre" }, headers: auth_headers(admin), as: :json
      pub_id = response.parsed_body.dig("publication", "id")
      expect(response.parsed_body.dig("context", "slots").map { |s| s["stock_source"] }).to all(eq("lunna"))
      expect(response.parsed_body.dig("publication", "checks", "pending").map { |c| c["message"] }.join).to include("sem estoque")

      post "/api/catalog_publications/#{pub_id}/stock", params: { stocks: { "v127" => "7", "v220" => "2" } }, headers: auth_headers(admin), as: :json
      expect(response).to have_http_status(:ok)
      expect(product.reload.variations.map { |v| v["stock"].to_f }).to eq([ 7.0, 2.0 ])
      expect(response.parsed_body.dig("context", "slots").map { |s| s["stock"] }).to eq([ 7.0, 2.0 ])
      expect(response.parsed_body.dig("publication", "checks", "pending").map { |c| c["message"] }.join).not_to include("sem estoque")
    end

    it "recusa estoque negativo" do
      post "/api/catalog_products/#{product.id}/publication", params: { channel: "mercado_livre" }, headers: auth_headers(admin), as: :json
      pub_id = response.parsed_body.dig("publication", "id")
      post "/api/catalog_publications/#{pub_id}/stock", params: { stocks: { "v127" => "-1" } }, headers: auth_headers(admin), as: :json
      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe "publicar em várias contas (14/12/2026)" do
    let!(:conta2) { create(:ml_account, company: company, nickname: "CONTA_2", scope: "offline_access read write") }

    it "cria um rascunho por conta, leva o que é comum e mantém o que é de cada conta; publica em todas as que passam" do
      post "/api/catalog_products/#{product.id}/publication", params: { channel: "mercado_livre" }, headers: auth_headers(admin), as: :json
      first_id = response.parsed_body.dig("publication", "id")
      post "/api/catalog_publications/#{first_id}/accounts", params: { account_id: conta2.id }, headers: auth_headers(admin), as: :json
      expect(response).to have_http_status(:created)
      second_id = response.parsed_body.dig("publication", "id")
      expect(response.parsed_body["group"].map { |g| g["nickname"] }).to contain_exactly(account.nickname, "CONTA_2")

      # comum: descrição vale para as duas; da conta: o título fica em cada uma
      patch "/api/catalog_publications/#{first_id}", params: { data: { description: "Nova descrição", listings: [ { title: "Título conta 1", price: 199.9, type: "classico" } ] } },
                                                     headers: auth_headers(admin), as: :json
      second = CatalogPublication.find(second_id)
      expect(second.data["description"]).to eq("Nova descrição")
      expect(second.data["listings"].first["title"]).not_to eq("Título conta 1")
      expect(second.data["account_id"]).to eq(conta2.id)

      allow(Catalog::Publishing::Checks).to receive(:call).and_return(Catalog::Publishing::Checks::Result.new(pending: [], warnings: []))
      post "/api/catalog_publications/#{first_id}/publish_all", params: { confirm: true }, headers: auth_headers(admin), as: :json
      expect(response).to have_http_status(:accepted)
      expect(response.parsed_body["report"].map { |r| r["started"] }).to eq([ true, true ])
      expect(CatalogPublication.where(id: [ first_id, second_id ]).pluck(:status).uniq).to eq([ "publicando" ])
    end

    it "tira uma conta do grupo (apaga o rascunho dela), mas não a última" do
      post "/api/catalog_products/#{product.id}/publication", params: { channel: "mercado_livre" }, headers: auth_headers(admin), as: :json
      first_id = response.parsed_body.dig("publication", "id")
      delete "/api/catalog_publications/#{first_id}/accounts", headers: auth_headers(admin), as: :json
      expect(response.parsed_body["errors"].join).to include("ao menos uma conta")
      post "/api/catalog_publications/#{first_id}/accounts", params: { account_id: conta2.id }, headers: auth_headers(admin), as: :json
      second_id = response.parsed_body.dig("publication", "id")
      delete "/api/catalog_publications/#{second_id}/accounts", headers: auth_headers(admin), as: :json
      expect(CatalogPublication.exists?(second_id)).to be(false)
      expect(response.parsed_body["group"].size).to eq(1)
    end
  end
end

