require "rails_helper"

# "Anunciar / Publicar" (30/11/2026): publicação simulada (cliente do ML falso; nada vai ao ML) e promoção.
RSpec.describe Catalog::Publishing::Publisher do
  # Cliente do ML de mentira: guarda o que seria enviado e responde como o ML.
  class FakeMlClient
    attr_reader :created, :uploads, :descriptions, :joined, :campaigns, :flex
    attr_accessor :fail_titles, :tags, :status, :offers, :by_sku, :multiget, :fee

    def initialize
      @created = []
      @uploads = []
      @descriptions = []
      @joined = []
      @campaigns = []
      @flex = []
      @fail_titles = []
      @tags = [ "user_product_seller" ]
      @status = "active"
      @offers = []
      @by_sku = []
      @multiget = []
      @fee = 20.0
    end

    def user(_id) = { "tags" => tags }
    def upload_picture(_bytes, filename:, mime:) = (@uploads << filename) && { "id" => "PIC-#{filename}" }

    def create_item(body)
      name = body[:family_name] || body[:title]
      if fail_titles.include?(name)
        raise Ml::Client::Error.new(status: 400, path: "/items", body: { message: "Validation error", cause: [ { type: "error", code: "item.attributes.missing_required", message: "The attributes [HAIR_TYPE] are required" } ] }.to_json)
      end
      @created << body
      { "id" => "MLB#{1000 + @created.size}", "permalink" => "https://ml/#{@created.size}", "status" => "active", "title" => "#{name} X" }
    end

    def create_description(id, text) = @descriptions << [ id, text ]
    def flex_enable_item(id) = @flex << id
    def items_by_seller_sku(_seller, _sku) = by_sku
    def items_multiget(_ids) = multiget
    def item_info(_id) = { "status" => status }
    def item_promotions(_id) = offers
    def listing_prices(price:, listing_type_id:, category_id:) = { "sale_fee_amount" => fee }
    def shipping_free_estimate(*, **) = { "coverage" => { "all_country" => { "list_cost" => 15.0 } } }
    def join_promotion(item_id, body) = @joined << [ item_id, body ]

    def create_seller_campaign(name:, start_date:, finish_date:)
      @campaigns << [ name, start_date, finish_date ]
      { "id" => "C-MLB#{@campaigns.size}" }
    end
  end

  let(:company) { create(:company, tax_pct: 10, fixed_expenses_pct: 3, min_margin_pct: 9) }
  let!(:account) { create(:ml_account, company: company, scope: "offline_access read write") }
  let(:client) { FakeMlClient.new }
  let(:product) do
    company.catalog_products.create!(
      kind: "variations", name: "Secador Turbo", brand: "Marca X", model: "T100", price: 199.9, cost_price: 60, condition: "novo",
      variation_axes: [ "Voltagem" ],
      variations: [ { "key" => "v127", "attrs" => { "Voltagem" => "127V" }, "sku" => "SEC-127", "stock" => 5 },
                    { "key" => "v220", "attrs" => { "Voltagem" => "220V" }, "sku" => "SEC-220", "stock" => 3 } ]
    )
  end
  let!(:cover) { product.assets.create!(kind: "foto", origin: "recorte", review_status: "aprovada", mime: "image/png", data: "a", position: 1) }
  let!(:own127) { product.assets.create!(kind: "foto", origin: "ia", review_status: "aprovada", mime: "image/jpeg", data: "b", position: 2, variation_key: "v127") }
  let!(:pending_photo) { product.assets.create!(kind: "foto", origin: "ia", review_status: "pendente", mime: "image/png", data: "c", position: 3) }
  let(:data) do
    { "account_id" => account.id, "category" => { "id" => "MLB5412", "attributes" => [ { "id" => "POWER", "name" => "Potência" } ] },
      "listings" => [ { "key" => "a", "title" => "Secador Turbo Marca X 2000W", "price" => 199.9, "type" => "classico", "eans" => { "v127" => "1", "v220" => "2" } },
                      { "key" => "b", "title" => "Secador Marca X Turbo Premium", "price" => 219.9, "type" => "premium", "eans" => { "v127" => "1", "v220" => "2" } } ],
      "description" => "Texto simples.", "technical_sheet" => [ { "name" => "Potência", "value" => "2000 W" } ],
      "variation_attributes" => { "Voltagem" => "VOLTAGE" },
      "package" => { "width" => 20, "height" => 12, "length" => 30, "weight" => 0.8, "extra" => true, "final" => { "width" => 25, "height" => 15, "length" => 35, "weight" => 1.1 } },
      "shipping" => { "free" => true, "flex" => true, "pickup" => false }, "warranty" => { "type" => "fabrica", "time" => 12, "unit" => "meses" },
      "promotion" => { "active" => true, "percent" => 10, "start" => Date.current.iso8601, "new_campaign" => false } }
  end
  let(:pub) { company.catalog_publications.create!(catalog_product: product, channel: "mercado_livre", status: "publicando", data: data, ml_account: account) }

  it "User Products: um item por variação, fotos na ordem (capa primeiro, só aprovadas) e enviadas uma vez, descrição e Flex" do
    described_class.call(pub, client: client)
    pub.reload
    expect(pub.status).to eq("publicado")
    expect(client.created.size).to eq(4) # 2 anúncios × 2 variações
    first = client.created.first
    expect(first).to include(family_name: "Secador Turbo Marca X 2000W", category_id: "MLB5412", listing_type_id: "gold_special", price: 199.9,
                             available_quantity: 5, currency_id: "BRL", condition: "new")
    expect(first).not_to have_key(:title)
    expect(first[:pictures]).to eq([ { id: "PIC-foto-#{own127.id}.jpg" }, { id: "PIC-foto-#{cover.id}.png" } ])
    expect(client.created[1][:pictures]).to eq([ { id: "PIC-foto-#{cover.id}.png" } ])
    expect(client.uploads).to contain_exactly("foto-#{own127.id}.jpg", "foto-#{cover.id}.png")
    expect(first[:attributes]).to include({ id: "BRAND", value_name: "Marca X" }, { id: "MODEL", value_name: "T100" }, { id: "GTIN", value_name: "1" },
                                          { id: "SELLER_SKU", value_name: "SEC-127" }, { id: "VOLTAGE", value_name: "127V" }, { id: "POWER", value_name: "2000 W" },
                                          { id: "SELLER_PACKAGE_WIDTH", value_name: "25 cm" }, { id: "SELLER_PACKAGE_WEIGHT", value_name: "1100 g" })
    expect(first[:sale_terms]).to eq([ { id: "WARRANTY_TYPE", value_name: "Garantia de fábrica" }, { id: "WARRANTY_TIME", value_name: "12 meses" } ])
    expect(first[:shipping]).to eq(mode: "me2", free_shipping: true, local_pick_up: false)
    expect(client.created[2]).to include(listing_type_id: "gold_pro", price: 219.9)
    expect(client.descriptions.size).to eq(4)
    expect(client.flex.size).to eq(4)
    expect(pub.results.dig("a", "items", "v127")).to include("id" => "MLB1001", "permalink" => "https://ml/1", "description" => "ok", "flex" => "ok")
    expect(pub.results["_model"]).to eq("user_products")
  end

  it "modelo anterior: um item por anúncio com o array de variações" do
    client.tags = []
    described_class.call(pub, client: client)
    expect(client.created.size).to eq(2)
    body = client.created.first
    expect(body[:title]).to eq("Secador Turbo Marca X 2000W")
    expect(body[:variations].map { |v| [ v[:attribute_combinations], v[:available_quantity] ] }).to eq(
      [ [ [ { id: "VOLTAGE", value_name: "127V" } ], 5 ], [ [ { id: "VOLTAGE", value_name: "220V" } ], 3 ] ]
    )
    expect(body[:variations].first[:attributes]).to eq([ { id: "GTIN", value_name: "1" }, { id: "SELLER_SKU", value_name: "SEC-127" } ])
  end

  it "erro num anúncio vira mensagem em português e não para os outros; tentar de novo não duplica o que já saiu" do
    client.fail_titles = [ "Secador Turbo Marca X 2000W" ]
    described_class.call(pub, client: client)
    pub.reload
    expect(pub.status).to eq("parcial")
    expect(pub.results.dig("a", "status")).to eq("erro")
    expect(pub.results.dig("a", "error")).to eq("Falta preencher um campo obrigatório da categoria: HAIR_TYPE.")
    expect(pub.results.dig("b", "status")).to eq("publicado")
    expect(client.created.size).to eq(2)

    client.fail_titles = []
    described_class.call(pub, client: client)
    expect(pub.reload.status).to eq("publicado")
    expect(client.created.size).to eq(4) # só o anúncio que faltava
    expect(client.uploads.size).to eq(2) # fotos reaproveitadas
  end

  it "tentativa anterior caiu entre criar e gravar: adota o anúncio criado no ML em vez de criar outro" do
    pub.update!(results: { "a" => { "status" => "publicando", "items" => { "v127" => { "creating_at" => 1.minute.ago.iso8601 } } } })
    client.by_sku = [ "MLB777" ]
    client.multiget = [ { "code" => 200, "body" => { "id" => "MLB777", "date_created" => 30.seconds.ago.iso8601, "listing_type_id" => "gold_special", "status" => "active", "permalink" => "https://ml/777" } } ]
    described_class.call(pub, client: client)
    pub.reload
    expect(pub.results.dig("a", "items", "v127")).to include("id" => "MLB777", "recovered" => true)
    expect(client.created.map { |b| b[:attributes].find { |a| a[:id] == "SELLER_SKU" }[:value_name] }).to eq(%w[SEC-220 SEC-127 SEC-220])
  end

  describe Catalog::Publishing::Promotion do
    before do
      described_class.name # carrega
      Catalog::Publishing::Publisher.call(pub, client: client)
      pub.reload
    end

    it "entra na campanha do ML compatível com o preço final já calculado (preço × (1 − %))" do
      client.offers = [ { "id" => "P-1", "type" => "DEAL", "status" => "candidate", "name" => "Black", "start_date" => (Date.current - 1).iso8601,
                          "finish_date" => (Date.current + 5).iso8601, "min_discounted_price" => 150, "max_discounted_price" => 190 } ]
      out = described_class.call(pub, client: client)
      expect(out["state"]).to eq("done")
      expect(client.joined.first).to eq([ "MLB1001", { promotion_id: "P-1", promotion_type: "DEAL", deal_price: 179.91 } ])
      expect(out["items"]["MLB1001"]).to include("state" => "aplicada", "final_price" => 179.91)
      # 219,90 × 0,9 = 197,91 fica acima do máximo da campanha: sem opção (criação não autorizada)
      expect(out["items"]["MLB1003"]).to include("state" => "sem_opcao")
      expect(out["items"]["MLB1003"]["message"]).to include("Black")
    end

    it "sem campanha compatível e com autorização: cria campanhas de até 14 dias e entra" do
      pub.update!(data: pub.data.deep_merge("promotion" => { "new_campaign" => true, "end" => (Date.current + 20).iso8601 }))
      out = described_class.call(pub, client: client)
      expect(client.campaigns.size).to eq(2)
      expect(client.campaigns.first[1..]).to eq([ "#{Date.current.iso8601}T00:00:00", "#{(Date.current + 13).iso8601}T23:59:59" ])
      expect(client.campaigns.last[1..]).to eq([ "#{(Date.current + 14).iso8601}T00:00:00", "#{(Date.current + 20).iso8601}T23:59:59" ])
      expect(client.joined.map { |j| j[1][:promotion_id] }.uniq).to eq([ "C-MLB1" ])
      expect(out["items"].values.map { |i| i["state"] }.uniq).to eq([ "aplicada" ])
    end

    it "margem abaixo da mínima ou sem custo: não aplica e explica" do
      client.fee = 90.0 # 179,91 − 60 − 90 − 15 frete − 18 imposto − 5,4 fixas < 0
      out = described_class.call(pub, client: client)
      expect(out["items"]["MLB1001"]["state"]).to eq("sem_margem")
      expect(out["items"]["MLB1001"]["message"]).to match(/prejuízo|abaixo da mínima/)
      expect(client.joined).to be_empty
    end

    it "anúncio ainda não ativo: espera a próxima tentativa" do
      client.status = "under_review"
      out = described_class.call(pub, client: client)
      expect(out["state"]).to eq("waiting")
      expect(out["items"]["MLB1001"]["state"]).to eq("aguardando")
    end
  end
end

RSpec.describe Catalog::Publishing::Prefill do
  it "descrição em HTML (vinda do ERP) vira texto simples, com parágrafos e itens em linhas" do
    html = "<p class=\"x\"><strong>SEUS CACHOS</strong></p><p>Secador&nbsp;potente.</p><ul><li>2.100W</li><li>Íons</li></ul>"
    expect(described_class.plain_text(html)).to eq("SEUS CACHOS\n\nSecador potente.\n\n- 2.100W\n- Íons")
    expect(described_class.plain_text("Texto simples.")).to eq("Texto simples.")
  end
end

RSpec.describe Catalog::ChannelListings do
  it "anúncios publicados pelo Lunna aparecem já no produto (um por anúncio, o primeiro item)" do
    company = create(:company)
    account = create(:ml_account, company: company)
    product = company.catalog_products.create!(kind: "simple", name: "Escova", sku: "ESC")
    company.catalog_publications.create!(catalog_product: product, status: "publicado", ml_account: account,
                                         data: { "listings" => [ { "key" => "a", "title" => "Escova Secadora" } ] },
                                         results: { "a" => { "status" => "publicado", "items" => { "_" => { "id" => "MLB9", "permalink" => "https://ml/9", "status" => "active" } } } })
    ml = described_class.call(company, product).find { |c| c[:key] == "mercado_livre" }
    expect(ml[:listings]).to contain_exactly(a_hash_including(id: "MLB9", url: "https://ml/9", status_label: "Ativo", published_by_lunna: true, account: "LOJA TESTE"))
  end
end
