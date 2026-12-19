require "rails_helper"

# "Anunciar / Publicar" (30/11/2026): publicação simulada (cliente do ML falso; nada vai ao ML) e promoção.
RSpec.describe Catalog::Publishing::Publisher do
  # Cliente do ML de mentira: guarda o que seria enviado e responde como o ML.
  class FakeMlClient
    attr_reader :created, :uploads, :descriptions, :flex
    attr_accessor :fail_titles, :tags, :by_sku, :multiget

    def initialize
      @created = []
      @uploads = []
      @descriptions = []
      @flex = []
      @fail_titles = []
      @tags = [ "user_product_seller" ]
      @by_sku = []
      @multiget = []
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
    def flex_subscriptions(_seller) = [ { "mode" => "FLEX", "status" => "in" } ]
    def items_by_seller_sku(_seller, _sku) = by_sku
    def items_multiget(_ids) = multiget
    def updates = (@updates ||= [])
    def update_item(id, body) = updates << [ id, body ]
    def item_full(_id) = { "variations" => [ { "id" => 11, "seller_custom_field" => "SEC-127" }, { "id" => 22, "attributes" => [ { "id" => "SELLER_SKU", "value_name" => "SEC-220" } ] } ] }
  end

  let(:company) { create(:company, tax_pct: 10, fixed_expenses_pct: 3, min_margin_pct: 9) }
  let!(:account) { create(:ml_account, company: company, scope: "offline_access read write") }
  let(:client) { FakeMlClient.new }
  # fotos para o ML (16/12/2026): JPEG com 1200 px; aqui sem o Python
  before { allow(Catalog::Images::Tools).to receive(:for_ml) { |bytes, *| "ML:#{bytes}" } }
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
      "promotion" => { "mode" => "margin", "no_automation" => false } }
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
    expect(first[:pictures]).to eq([ { id: "PIC-foto-#{own127.id}.jpg" }, { id: "PIC-foto-#{cover.id}.jpg" } ])
    expect(client.created[1][:pictures]).to eq([ { id: "PIC-foto-#{cover.id}.jpg" } ])
    expect(client.uploads).to contain_exactly("foto-#{own127.id}.jpg", "foto-#{cover.id}.jpg")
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

  it "1 unidade e zerar depois (15/12/2026): variação sem estoque vai com 1 e é zerada no ML logo depois; a com estoque não muda" do
    product.update!(variations: product.variations.map { |v| v["key"] == "v220" ? v.merge("stock" => 0) : v })
    pub.update!(data: pub.data.merge("stock_one_then_zero" => true, "listings" => [ pub.data["listings"].first ]))
    ctx = Catalog::Publishing::Context.new(product, pub)
    expect(Catalog::Publishing::Checks.call(pub, ctx)[:pending].map { |c| c[:message] }.grep(/estoque/)).to be_empty
    described_class.call(pub, client: client)
    pub.reload
    expect(client.created.map { |b| b[:available_quantity] }).to eq([ 5, 1 ])
    expect(client.updates).to eq([ [ pub.results.dig("a", "items", "v220", "id"), { available_quantity: 0 } ] ])
    expect(pub.results.dig("a", "items", "v220")).to include("zeroed" => "ok")
    expect(pub.results.dig("a", "items", "v127")).not_to have_key("zeroed")
  end

  it "estoque a publicar informado na conferência (16/12/2026): vale só no anúncio, tira a pendência e não é zerado" do
    product.update!(variations: product.variations.map { |v| v.merge("stock" => 0) })
    pub.update!(data: pub.data.merge("stock_one_then_zero" => true, "publish_stock" => { "v127" => 7 }, "listings" => [ pub.data["listings"].first ]))
    ctx = Catalog::Publishing::Context.new(product, pub)
    checks = Catalog::Publishing::Checks.call(pub, ctx)
    expect(checks[:pending].map { |c| c[:message] }.grep(/estoque/)).to be_empty
    expect(checks[:warnings].map { |c| c[:message] }.grep(/127V.*1 unidade/)).to be_empty
    described_class.call(pub, client: client)
    expect(client.created.map { |b| b[:available_quantity] }).to eq([ 7, 1 ]) # 127V: o informado; 220V: 1 e zera
    expect(client.updates.size).to eq(1)
    expect(product.reload.variations.map { |v| v["stock"] }).to eq([ 0, 0 ]) # o estoque do produto não muda
  end

  it "1 unidade e zerar depois no modelo anterior: zera só a variação que foi com 1, pelo id dela no ML" do
    client.tags = []
    product.update!(variations: product.variations.map { |v| v["key"] == "v220" ? v.merge("stock" => 0) : v })
    pub.update!(data: pub.data.merge("stock_one_then_zero" => true, "listings" => [ pub.data["listings"].first ]))
    described_class.call(pub, client: client)
    expect(client.created.first[:variations].map { |v| v[:available_quantity] }).to eq([ 5, 1 ])
    expect(client.updates.last).to eq([ "MLB1001", { variations: [ { id: 22, available_quantity: 0 } ] } ])
  end

  it "variação recusada pelo ML não para as outras; Publicar de novo cria só a que faltou (16/12/2026)" do
    pub.update!(data: pub.data.merge("listings" => [ pub.data["listings"].first ]))
    def client.create_item(body)
      if body[:attributes].any? { |a| a[:id] == "SELLER_SKU" && a[:value_name] == "SEC-127" } && !@deixou
        @deixou = true
        raise Ml::Client::Error.new(status: 400, path: "/items", body: { message: "Validation error", cause: [ { type: "error", code: "item.pictures.invalid", message: "bad picture" } ] }.to_json)
      end
      super
    end
    described_class.call(pub, client: client)
    pub.reload
    expect(client.created.size).to eq(1) # a 220V subiu mesmo com a 127V recusada
    expect(pub.results.dig("a", "items", "v220", "id")).to be_present
    expect(pub.results.dig("a", "items", "v127", "error")).to be_present
    expect(pub.results.dig("a", "error")).to include("1 de 2 variações não subiu", "127V", "Publicar de novo")
    described_class.call(pub, client: client)
    expect(client.created.size).to eq(2)
    expect(pub.reload.results.dig("a", "status")).to eq("publicado")
  end

  describe "falha momentânea do ML (19/12/2026)" do
    before { allow_any_instance_of(described_class).to receive(:pause) { |_, s| waits << s } }

    let(:waits) { [] }
    # recusa com 500 as N primeiras vezes cada [título, SKU] da lista
    def flaky(times)
      client.define_singleton_method(:create_item) do |body|
        key = [ body[:family_name], body[:attributes].find { |a| a[:id] == "SELLER_SKU" }[:value_name] ]
        if (times[key] ||= 0).positive?
          times[key] -= 1
          raise Ml::Client::Error.new(status: 500, path: "/items", body: { message: "Oops! Something went wrong...", error: "internal_server_error" }.to_json)
        end
        super(body)
      end
    end

    it "tenta de novo sozinho só a que faltou, depois de uma espera" do
      flaky({ [ "Secador Turbo Marca X 2000W", "SEC-127" ] => 1 })
      described_class.call(pub, client: client)
      expect(pub.reload.status).to eq("publicado")
      expect(client.created.size).to eq(4)
      expect(waits).to eq([ 30 ])
      expect(pub.results.dig("a", "items", "v127")).not_to have_key("error")
    end

    it "persistindo, lista todas as que faltaram e diz que não há o que corrigir; Publicar de novo cria as que faltam, sem adotar a do outro anúncio" do
      flaky({ [ "Secador Turbo Marca X 2000W", "SEC-127" ] => 3 })
      described_class.call(pub, client: client)
      pub.reload
      expect(waits).to eq([ 30, 60 ])
      expect(pub.results.dig("a", "error")).to include("1 de 2 variações não subiu", "127V", "Não há nada para corrigir", "Publicar de novo")
      expect(pub.results.dig("a", "error")).not_to match(/Corrija|Oops/)
      expect(client.created.size).to eq(3)

      # o outro anúncio tem o mesmo SKU e tipo, criado depois daquela tentativa: é o caso real da MANUORTIZ
      outro = pub.results.dig("b", "items", "v127", "id")
      client.by_sku = [ outro ]
      client.multiget = [ { "code" => 200, "body" => { "id" => outro, "date_created" => Time.current.iso8601, "listing_type_id" => "gold_special", "status" => "active" } } ]
      described_class.call(pub, client: client)
      pub.reload
      expect(pub.status).to eq("publicado")
      expect(client.created.size).to eq(4)
      expect(client.created.last).to include(family_name: "Secador Turbo Marca X 2000W")
      ids = %w[a b].flat_map { |k| pub.results.dig(k, "items").values.map { |i| i["id"] } }
      expect(ids.uniq.size).to eq(4)
    end

    it "não adota anúncio do mesmo SKU com outro título; sem resposta do ML não repete sozinho" do
      pub.update!(data: pub.data.merge("listings" => [ pub.data["listings"].first ]), results: { "a" => { "items" => { "v127" => { "creating_at" => 1.minute.ago.iso8601 } } } })
      client.by_sku = [ "MLB777" ]
      client.multiget = [ { "code" => 200, "body" => { "id" => "MLB777", "family_name" => "Outro anúncio", "date_created" => Time.current.iso8601, "listing_type_id" => "gold_special" } } ]
      allow(client).to receive(:create_item).and_raise(Ml::Client::Error.new(status: nil, path: "/items", body: "timeout"))
      described_class.call(pub, client: client)
      expect(pub.reload.results.dig("a", "items", "v127", "id")).to be_nil
      expect(waits).to eq([])
    end

    it "conta sem Flex: não pede item a item e avisa uma vez" do
      allow(client).to receive(:flex_subscriptions).and_raise(Ml::Client::NotFound.new(status: 404, path: "/flex", body: "{}"))
      described_class.call(pub, client: client)
      pub.reload
      expect(client.flex).to eq([])
      expect(pub.results.dig("a", "note")).to include("não tem o Flex ativo")
      expect(pub.results.dig("a", "items").values.filter_map { |i| i["warning"] }).to eq([])
    end
  end

  it "fotos sobem em JPEG ajustado para o ML (lado maior de 1200 px)" do
    described_class.call(pub, client: client)
    expect(Catalog::Images::Tools).to have_received(:for_ml).with("a").at_least(:once)
    expect(client.uploads).to all(end_with(".jpg"))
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

  it "promoção: grava as regras da seção Promoções em cada anúncio criado (margem ou valor; Não automatizar)" do
    pub.update!(data: data.merge("promotion" => { "mode" => "margin", "min_margin_pct" => 12.0, "max_margin_pct" => 30.0, "no_automation" => false }))
    described_class.call(pub, client: client)
    settings = account.ml_promotion_settings.order(:item_id)
    expect(settings.map(&:item_id)).to eq(%w[MLB1001 MLB1002 MLB1003 MLB1004])
    expect(settings.first).to have_attributes(sku: "SEC-127", limit_mode: "margin", min_margin_pct: 12, max_margin_pct: 30, automation_enabled: true, min_price: nil)
    expect(pub.reload.results.dig("a", "items", "v127", "promotion_rules")).to eq("ok")

    pub2 = company.catalog_publications.create!(catalog_product: product, status: "publicando", ml_account: account,
                                                data: data.merge("promotion" => { "mode" => "price", "min_price" => 150.0, "max_price" => nil, "no_automation" => true }))
    described_class.call(pub2, client: client)
    expect(account.ml_promotion_settings.find_by(item_id: "MLB1005")).to have_attributes(limit_mode: "price", min_price: 150, max_price: nil, min_margin_pct: nil, automation_enabled: false)
  end

  it "promoção sem limites na tela: grava vazio (vale a margem padrão da empresa, como na seção Promoções)" do
    pub.update!(data: data.merge("promotion" => { "mode" => "margin", "no_automation" => false }))
    described_class.call(pub, client: client)
    expect(account.ml_promotion_settings.first).to have_attributes(min_margin_pct: nil, max_margin_pct: nil, automation_enabled: true)
  end

  it "fotos: só as escolhidas, na ordem do rascunho (a primeira é a capa); tirar não apaga do produto" do
    pub.update!(data: data.merge("photos" => { "v127" => { "order" => [ cover.id, own127.id ], "off" => [] },
                                               "v220" => { "order" => [ pending_photo.id, cover.id ], "off" => [] } }))
    described_class.call(pub, client: client)
    expect(client.created[0][:pictures]).to eq([ { id: "PIC-foto-#{cover.id}.jpg" }, { id: "PIC-foto-#{own127.id}.jpg" } ])
    expect(client.created[1][:pictures]).to eq([ { id: "PIC-foto-#{pending_photo.id}.jpg" }, { id: "PIC-foto-#{cover.id}.jpg" } ]) # escolhida pelo usuário

    ctx = Catalog::Publishing::Context.new(product, pub.tap { |x| x.data["photos"] = { "v127" => { "order" => [], "off" => [ cover.id ] } } })
    expect(ctx.kept_for("v127")).to eq([ own127 ])
    expect(ctx.candidates_for("v127")).to include(cover)
    expect(product.assets.reload).to include(cover)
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

RSpec.describe Catalog::Publishing::PhotoMatch do
  # IA de mentira: devolve os pares que o teste mandar e um custo
  class FakeRouter
    attr_reader :calls

    def initialize(reply) = (@reply = reply) && (@calls = 0)

    def json(_model, _prompt, urls, max_tokens:)
      @calls += 1
      raise Catalog::Images::OpenRouter::Error, "fora do ar" if @reply == :error

      [ @reply, 0.01 * urls.size / 10 ]
    end
  end

  let(:company) { create(:company) }
  let(:product) do
    company.catalog_products.create!(kind: "variations", name: "Blusa", variation_axes: [ "Cor" ],
                                     variations: [ { "key" => "az", "attrs" => { "Cor" => "Azul" }, "sku" => "B-AZ" }, { "key" => "am", "attrs" => { "Cor" => "Amarela" }, "sku" => "B-AM" } ])
  end
  let(:tools) { Class.new { def self.thumb(bytes, _size) = bytes } }
  def foto(key, scene, pos) = product.assets.create!(kind: "foto", origin: "ia", review_status: "aprovada", scene: scene, variation_key: key, mime: "image/jpeg", data: "x#{pos}", position: pos)

  before { stub_env("LUNNA_PLATFORM_OPENROUTER_KEY" => "k") }

  it "a IA casa as equivalentes; a ordem e as tiradas da variação 1 valem nas outras; foto geral casa pelo arquivo; sobra vai para o fim" do
    geral = foto(nil, "capa", 1)
    az_corrida = foto("az", "uso", 2)
    az_arte = foto("az", "arte_hero_1", 3)
    az_tirada = foto("az", "detalhe", 4)
    am_arte = foto("am", "arte_hero_1", 5)
    am_corrida = foto("am", "uso", 6)
    am_detalhe = foto("am", "detalhe", 7)
    am_extra = foto("am", "pessoa", 8)
    pub = company.catalog_publications.create!(catalog_product: product, data: { "photos" => {} })
    # R1 = arte azul, R2 = corrida azul, R3 = detalhe azul (tirada); A1 arte, A2 corrida, A3 detalhe, A4 pessoa (sem par).
    # A resposta também traz um id inventado (A9) e uma foto repetida (A2 de novo): o código ignora.
    router = FakeRouter.new({ "pares" => [ { "r" => "R1", "a" => "A1" }, { "r" => "R2", "a" => "A2" }, { "r" => "R3", "a" => "A3" }, { "r" => "R2", "a" => "A9" }, { "r" => "R1", "a" => "A2" } ] })
    result = described_class.call(pub, source: "az", order: [ geral.id, az_arte.id, az_corrida.id ], off: [ az_tirada.id ], user: nil, router: router, tools: tools)

    expect(result.photos["az"]).to eq("order" => [ geral.id, az_arte.id, az_corrida.id ], "off" => [ az_tirada.id ])
    expect(result.photos["am"]["order"]).to eq([ geral.id, am_arte.id, am_corrida.id, am_extra.id ])
    expect(result.photos["am"]["off"]).to eq([ am_detalhe.id ])
    expect(result.report).to eq([ { slot: "am", name: "Amarela", matched: 3, shared: 1, unmatched: 1, method: "ia", note: nil } ])
    expect(CatalogImageGeneration.where(purpose: "ordem_fotos").count).to eq(1)
  end

  it "IA fora do ar: casa pelo papel na galeria e avisa" do
    az1 = foto("az", "uso", 1)
    az2 = foto("az", "arte_hero_1", 2)
    am2 = foto("am", "arte_hero_1", 3)
    am1 = foto("am", "uso", 4)
    pub = company.catalog_publications.create!(catalog_product: product, data: {})
    result = described_class.call(pub, source: "az", order: [ az2.id, az1.id ], off: [], user: nil, router: FakeRouter.new(:error), tools: tools)
    expect(result.photos["am"]["order"]).to eq([ am2.id, am1.id ])
    expect(result.report.first).to include(method: "papel", note: a_string_including("A IA não respondeu"))
  end
end

RSpec.describe Catalog::Publishing::MlPayload do
  it "EAN em branco não é pendência; com a categoria pedindo, vai o motivo de não ter EAN" do
    company = create(:company)
    create(:ml_account, company: company)
    product = company.catalog_products.create!(kind: "simple", name: "Escova", sku: "ESC", brand: "X")
    pub = company.catalog_publications.create!(catalog_product: product, data: {
      "category" => { "id" => "MLB1", "attributes" => [ { "id" => "GTIN", "name" => "EAN", "required" => true },
                                                         { "id" => "EMPTY_GTIN_REASON", "name" => "Motivo", "values" => [ { "id" => "17055159", "name" => "Outro motivo" }, { "id" => "17055160", "name" => "O produto não tem código cadastrado" } ] } ] },
      "listings" => [ { "key" => "a", "title" => "Escova", "price" => 10, "type" => "classico", "eans" => {} } ] })
    ctx = Catalog::Publishing::Context.new(product, pub)
    body = described_class.bodies(pub, ctx, pub.listings[0], user_products: true, pictures: ->(_k) { [] }).first[:body]
    expect(body[:attributes]).to include({ id: "EMPTY_GTIN_REASON", value_id: "17055160" })
    expect(body[:attributes].map { |a| a[:id] }).not_to include("GTIN")
    expect(Catalog::Publishing::Checks.call(pub, ctx).pending.map { |c| c[:message] }.grep(/EAN/)).to eq([])
  end
end

RSpec.describe Catalog::Publishing::SpecFill do
  class SpecRouter
    attr_reader :prompt

    def initialize(reply) = @reply = reply

    def json(_model, prompt, _urls, max_tokens:)
      @prompt = prompt
      [ @reply, 0.02 ]
    end
  end

  let(:company) { create(:company) }
  let(:product) do
    company.catalog_products.create!(kind: "variations", name: "Secador Turbo 2100W", brand: "Gama", model: "Eleganza", variation_axes: [ "Voltagem" ],
                                     technical_sheet: [ { "name" => "Velocidades", "value" => "2" } ], description: "Potência de 2100W. Cabo de 1,8 m.",
                                     variations: [ { "key" => "v1", "attrs" => { "Voltagem" => "127V" }, "sku" => "A" }, { "key" => "v2", "attrs" => { "Voltagem" => "220V" }, "sku" => "B" } ])
  end
  let(:attrs) do
    [ { "id" => "BRAND", "name" => "Marca", "required" => true }, { "id" => "VOLTAGE", "name" => "Voltagem", "variation" => true },
      { "id" => "SPEEDS", "name" => "Velocidades", "value_type" => "number" },
      { "id" => "POWER", "name" => "Potência", "value_type" => "number_unit", "units" => [ "W" ], "required" => true },
      { "id" => "CABLE_LENGTH", "name" => "Comprimento do cabo", "value_type" => "number_unit", "units" => [ "m", "cm" ] },
      { "id" => "IS_FOLDABLE", "name" => "É dobrável", "value_type" => "boolean", "values" => [ { "id" => "242085", "name" => "Sim" }, { "id" => "242084", "name" => "Não" } ] },
      { "id" => "MATERIAL", "name" => "Material", "value_type" => "list", "values" => [ { "id" => "1", "name" => "Plástico" } ] },
      { "id" => "MAIN_COLOR", "name" => "Cor principal", "value_type" => "list", "variation" => true, "values" => [ { "id" => "9", "name" => "Preto" } ] },
      { "id" => "MOTOR", "name" => "Motor", "value_type" => "string", "required" => true } ]
  end
  let(:pub) do
    company.catalog_publications.create!(catalog_product: product, data: {
      "category" => { "id" => "MLB5412", "attributes" => attrs }, "variation_attributes" => { "Voltagem" => "VOLTAGE" },
      "ml_attributes" => { "MATERIAL" => { "value_id" => "1", "value_name" => "Plástico", "source" => "usuario" } } })
  end

  it "ligação direta pela ficha, IA para o resto, resposta conferida pelo código e o que o usuário digitou fica" do
    router = SpecRouter.new({
      "valores" => { "POWER" => { "value_name" => "2100W", "fonte" => "descricao" }, "CABLE_LENGTH" => { "value_name" => "1,8 m", "fonte" => "descricao" },
                     "IS_FOLDABLE" => { "value_id" => "-1", "fonte" => "descricao" }, "MATERIAL" => { "value_id" => "1", "fonte" => "descricao" },
                     "INVENTADO" => { "value_name" => "x" }, "SPEEDS" => { "value_name" => "3" }, "MOTOR" => { "value_name" => "DC", "fonte" => "nada" } },
      "por_variacao" => { "v1" => { "MAIN_COLOR" => { "value_id" => "9", "fonte" => "variacao" } }, "v9" => { "MAIN_COLOR" => { "value_id" => "9" } },
                          "v2" => { "MAIN_COLOR" => { "value_id" => "777" } } } })
    r = described_class.call(pub, user: nil, router: router)
    expect(r.attributes["SPEEDS"]).to include("value_name" => "2", "source" => "ficha") # a ficha ganha da IA
    expect(r.attributes["POWER"]).to eq("value_name" => "2100 W", "source" => "ia", "origin" => "descricao")
    expect(r.attributes["CABLE_LENGTH"]).to include("value_name" => "1.8 m")
    expect(r.attributes["IS_FOLDABLE"]).to include("value_id" => "-1")
    expect(r.attributes["MATERIAL"]).to include("source" => "usuario")
    expect(r.attributes).not_to have_key("INVENTADO")
    expect(r.attributes).not_to have_key("BRAND") # vai sozinho (marca do produto)
    expect(r.attributes).not_to have_key("VOLTAGE") # eixo da variação
    expect(r.per_variation).to eq("v1" => { "MAIN_COLOR" => { "value_id" => "9", "value_name" => "Preto", "source" => "ia", "origin" => "variacao" } })
    expect(r.summary).to include("total" => 7, "missing_required" => [], "cost_usd" => 0.02)
    expect(router.prompt).not_to include("BRAND (")
    expect(CatalogImageGeneration.where(purpose: "ficha").count).to eq(1)
  end

  it "valor fora da lista fechada ou unidade não aceita é descartado; obrigatório sem dado aparece no resumo" do
    router = SpecRouter.new({ "valores" => { "POWER" => { "value_name" => "2100 HP" }, "MATERIAL" => { "value_id" => "999" }, "IS_FOLDABLE" => { "value_name" => "Talvez" } } })
    pub.update!(data: pub.data.merge("ml_attributes" => {}))
    r = described_class.call(pub, user: nil, router: router)
    expect(r.attributes.keys).to eq([ "SPEEDS" ])
    expect(r.summary["missing_required"]).to eq([ "Potência", "Motor" ])
  end
end
