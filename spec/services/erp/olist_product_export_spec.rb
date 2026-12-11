require "rails_helper"

# Exportar para o ERP (11/12/2026): nunca fala com o Olist de verdade aqui — cliente simulado.
RSpec.describe Erp::OlistProductExport do
  let(:company) { create(:company) }
  let!(:connection) { create(:olist_connection, company: company) }
  let(:product) do
    company.catalog_products.create!(kind: "simple", source: "lunna", status: "pronto", name: "Máscara Capilar", sku: "MASC-1", price: 49.9,
                                     cost_price: 20, initial_stock: 15, ncm: "33059000", brand: "Marca X", titles: [ "Título A" ])
  end

  class FakeOlist
    attr_reader :created, :stocks
    def initialize(existing: []) = (@existing = existing; @stocks = [])
    def products(params) = { "itens" => @existing.select { |i| i["sku"] == params[:codigo] } }
    def create_product(body) = (@created = body; { "id" => 999 })
    def post_stock(id, **kw) = @stocks << [ id, kw ]
  end

  it "cria no Olist só com os campos que ele tem, lança o estoque inicial e passa o produto para o ERP" do
    fake = FakeOlist.new
    r = described_class.new(company, user: nil, client: fake).call(product)
    expect(r.status).to eq("created")
    expect(fake.created).to include("sku" => "MASC-1", "descricao" => "Máscara Capilar", "tipo" => "S", "ncm" => "3305.90.00")
    expect(fake.created["precos"]).to eq("preco" => 49.9, "precoCusto" => 20.0)
    expect(fake.created.to_json).not_to include("Título A", "Marca X")
    expect(fake.stocks).to eq([ [ 999, { type: "B", quantity: 15.0, unit_price: 20.0, note: "Estoque inicial (Lunna)" } ] ])
    expect(product.reload).to have_attributes(source: "erp", erp_key: "olist", erp_id: 999)
    expect(product.erp_exports["olist"]).to include("id" => 999, "linked" => false)
  end

  it "não duplica: SKU já no Olist volta como 'exists' e só vincula quando pedido" do
    fake = FakeOlist.new(existing: [ { "id" => 55, "sku" => "MASC-1", "descricao" => "Máscara antiga" } ])
    svc = described_class.new(company, user: nil, client: fake)
    expect(svc.call(product).status).to eq("exists")
    expect(fake.created).to be_nil
    r = svc.call(product, link: true)
    expect(r.status).to eq("linked")
    expect(fake.created).to be_nil
    expect(product.reload.erp_id).to eq(55)
  end

  it "prévia lista o que vai e o que fica de fora" do
    r = described_class.new(company, user: nil, client: FakeOlist.new).preview(product)
    expect(r.status).to eq("ready")
    expect(r.preview[:ignored].join).to include("títulos sugeridos", "marca")
    expect(r.preview[:sends].join).to include("Estoque inicial (15)")
  end

  it "manda palavras-chave em lista e NCM com pontos, como o Olist espera" do
    product.update!(keywords: "rimel, boca rosa")
    fake = FakeOlist.new
    described_class.new(company, user: nil, client: fake).call(product)
    expect(fake.created.dig("seo", "keywords")).to eq([ "rimel", "boca rosa" ])
    expect(fake.created["ncm"]).to eq("3305.90.00")
  end

  it "recusa do Olist vira motivo em português e o produto continua no Lunna" do
    fake = FakeOlist.new
    def fake.create_product(_) = raise(Olist::Client::Error.new(status: 400, path: "/produtos", body: { mensagem: "Dados inválidos", detalhes: [ { campo: "seo.keywords", mensagem: "deve ser uma lista" } ] }.to_json))
    expect { described_class.new(company, user: nil, client: fake).call(product) }
      .to raise_error(described_class::Invalid, /nada foi criado.*Dados inválidos — seo.keywords: deve ser uma lista/)
    expect(product.reload.source).to eq("lunna")
  end

  it "recusa produto que já é do ERP" do
    product.update!(source: "erp", erp_key: "olist", erp_id: 1)
    expect { described_class.new(company, user: nil, client: FakeOlist.new).call(product) }.to raise_error(described_class::Invalid)
  end
end

RSpec.describe Olist::Client do
  it "LUNNA_ERP_WRITES=off barra a escrita antes de chamar o Olist" do
    ENV["LUNNA_ERP_WRITES"] = "off"
    client = described_class.new(build(:olist_connection))
    expect { client.create_product({}) }.to raise_error(Olist::Client::Error, /LUNNA_ERP_WRITES=off/)
  ensure
    ENV.delete("LUNNA_ERP_WRITES")
  end
end

RSpec.describe Olist::Client do
  it "erro do Olist com acento cortado no meio não quebra a mensagem" do
    body = ("á" * 600).b
    response = Struct.new(:status, :body).new(400, body)
    client = described_class.new(build(:olist_connection))
    expect { client.send(:raise_for, response, "/produtos") }.to raise_error(Olist::Client::Error) { |e| expect(e.message).to be_valid_encoding }
  end
end
