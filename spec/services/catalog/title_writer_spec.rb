require "rails_helper"

# Títulos de 55 a 60 caracteres e palavras-chave das buscas reais (18/12/2026). IA, Google e Mercado Livre simulados.
RSpec.describe Catalog::TitleWriter do
  let(:company) { create(:company) }
  let(:product) do
    company.catalog_products.create!(kind: "variations", name: "Pó Compacto Translúcido Boca Rosa 9g", brand: "Boca Rosa", category: "Maquiagem > Pó Facial",
                                     variation_axes: [ "Cor" ], variations: [ { "attrs" => { "Cor" => "Jujuba" } }, { "attrs" => { "Cor" => "Cocada" } }, { "attrs" => { "Cor" => "Rosa" } } ])
  end
  let(:google) { { "pó compacto" => [ "pó compacto", "pó compacto boca rosa", "pó compacto vult" ], "pó translúcido" => [ "pó translúcido", "pó compacto boca rosa" ] } }
  let(:http) do
    Faraday.new do |f|
      f.adapter(:test) do |s|
        s.get("/complete/search") { |env| [ 200, {}, [ env.params["q"], google.fetch(env.params["q"], []) ].to_json ] }
      end
    end
  end
  let(:ml) do
    instance_double(Ml::Client).tap do |c|
      allow(c).to receive(:domain_discovery).and_return([ { "category_id" => "MLB3" } ])
      allow(c).to receive(:category).and_return({ "path_from_root" => [ { "id" => "MLB1" }, { "id" => "MLB2" }, { "id" => "MLB3" } ] })
      allow(c).to receive(:trends).with("MLB3").and_raise(Ml::Client::NotFound.new(status: 404, path: "/trends"))
      allow(c).to receive(:trends).with("MLB2").and_return([ { "keyword" => "blush cremoso" }, { "keyword" => "po compacto" }, { "keyword" => "po facial" } ])
    end
  end

  # chat falso: devolve as respostas na ordem e guarda os pedidos
  def chat(*replies)
    Class.new do
      attr_reader :asked
      def initialize(replies) = (@replies = replies) && (@asked = [])
      def call(_company, system:, user:, **) = (@asked << [ system, user ]) && (@replies.size > 1 ? @replies.shift : @replies.first)
    end.new(replies)
  end

  before { Rails.cache.clear }

  it "junta Google e Mercado Livre por relevância, com a categoria de cima quando a do produto não tem lista" do
    r = Catalog::SearchTerms.call([ "pó compacto", "pó translúcido" ], ml_client: ml, http: http)

    first = r.terms.first
    expect(first).to include("term" => "pó compacto", "google" => 1, "ml" => 2, "level" => "alta") # nas duas fontes, com acento
    expect(r.terms.map { |t| t["term"] }).to include("pó facial").and(satisfy { |l| l.exclude?("blush cremoso") }) # sem relação com o produto
    expect(r.terms.find { |t| t["term"] == "pó compacto boca rosa" }).to include("hits" => 2, "ml" => nil)
  end

  it "só aceita título de 55 a 60 caracteres: completa o curto, recusa o resto e pede de novo" do
    ai = chat(
      { "palavras_chave" => [ 1, 2, 99 ], "outras_marcas" => [], "complementos" => [ "Tom Cocada", "Maquiagem", "Facial", "Fosco", "Pele" ],
        "titulos" => [ "Pó Compacto Translúcido Boca Rosa 9g Acabamento", "Pó Compacto Boca Rosa Jujuba 9g Efeito Matte Aveludado Pele", "Pó Compacto" ], "x" => 0 },
      { "titulos" => [ "Boca Rosa Pó Translúcido Compacto 9g Maquiagem Pele Fosco", "Pó Facial Compacto Translúcido Boca Rosa Controle Brilho 9g",
                       "Maquiagem Boca Rosa Pó Compacto Translúcido Selador Pele 9g" ] }
    )
    result = described_class.call(product, seeds: [ "pó compacto", "pó translúcido" ], ml_client: ml, http: http, chat: ai)

    expect(result[:titles].size).to eq(4)
    expect(result[:titles].map(&:size)).to all(be_between(55, 60))
    expect(result[:titles].first).to start_with("Pó Compacto Translúcido Boca Rosa 9g Acabamento ")
    expect(result[:titles].join).not_to match(/Jujuba|Cocada/) # tira a variação e completa de novo
    expect(result[:titles].second).to start_with("Pó Compacto Boca Rosa 9g Efeito Matte Aveludado Pele ")
  end

  it "palavras-chave são só buscas da lista, sem outras marcas, na ordem de relevância" do
    vult = Catalog::SearchTerms.call([ "pó compacto", "pó translúcido" ], ml_client: ml, http: http).terms.index { |t| t["term"] == "pó compacto vult" } + 1
    ai = chat({ "palavras_chave" => [ 2, 1, vult, 500 ], "outras_marcas" => [ vult ], "titulos" => [], "complementos" => [] })
    result = described_class.call(product, seeds: [ "pó compacto", "pó translúcido" ], ml_client: ml, http: http, chat: ai)

    expect(result[:keywords].split(", ").first).to eq("pó compacto")
    expect(result[:keywords].split(", ").size).to eq(2)
    expect(result[:research]["terms"].select { |t| t["used"] }.size).to eq(2)
    expect(result[:warnings].join).to include("0 de 4 títulos")
  end

  it "recusa repetição, oferta, preposição no fim e marca não conta como variação" do
    w = described_class.new(product, [], nil, nil, nil)
    expect(w.reject_reason("Pó Compacto Boca Rosa Compacto Translúcido Maquiagem Fosco 9g".first(60))).to eq("palavra repetida")
    expect(w.reject_reason("Pó Compacto Translúcido Boca Rosa Maquiagem Frete Grátis 9g")).to include("não permitido")
    expect(w.reject_reason("Pó Compacto Translúcido Boca Rosa 9g Maquiagem Facial Com")).to include("preposição")
    expect(w.reject_reason("Pó Compacto Translúcido Boca Rosa 9g Maquiagem Facial Pele")).to be_nil # cor "Rosa" faz parte da marca
  end

  it "título todo em maiúsculas é corrigido, não recusado" do
    w = described_class.new(product, [], nil, nil, nil)
    expect(w.tidy_case("PÓ COMPACTO TRANSLÚCIDO BOCA ROSA 9G COM ACABAMENTO FOSCO")).to eq("Pó Compacto Translúcido Boca Rosa 9g com Acabamento Fosco")
    expect(w.tidy_case("Pó Compacto 9g")).to eq("Pó Compacto 9g")
    expect(described_class.complete("Pó Compacto Translúcido Boca Rosa 9g Média", [ "acabamento fosco" ])).to eq("Pó Compacto Translúcido Boca Rosa 9g Média Acabamento Fosco")
    expect(w.reject_reason("Pó Translúcido Boca Rosa 9g Pó Facial Compacto Maquiagem")).to eq("palavra repetida")
  end

  it "sem nenhuma fonte, não inventa palavra-chave medida e avisa" do
    off = Faraday.new { |f| f.adapter(:test) { |s| s.get("/complete/search") { [ 503, {}, "" ] } } }
    result = described_class.call(product, seeds: [ "pó compacto" ], ml_client: nil, http: off, chat: chat({ "titulos" => [] }))
    expect(result[:keywords]).to be_nil
    expect(result[:warnings].join).to include("não foram medidas")
  end
end

RSpec.describe "POST /api/catalog_products/:id/titles", type: :request do
  let(:company) { create(:company) }
  let(:admin) { create(:user, :admin, company: company) }
  let(:product) { company.catalog_products.create!(kind: "simple", name: "Pó Compacto", titles: [ "curto" ], keywords: "x", description: "fica") }

  it "troca só títulos e palavras-chave e guarda as buscas usadas" do
    allow(Catalog::TitleWriter).to receive(:call).and_return({ titles: [ "T" * 56 ], keywords: "pó compacto", warnings: [ "aviso" ], research: { "terms" => [ { "term" => "pó compacto" } ] } })
    post "/api/catalog_products/#{product.id}/titles", headers: auth_headers(admin), as: :json

    expect(json).to include("titles" => [ "T" * 56 ], "keywords" => "pó compacto", "description" => "fica", "title_warnings" => [ "aviso" ])
    expect(json["keyword_research"]["terms"].first["term"]).to eq("pó compacto")
  end

  it "sem título na faixa, não muda nada" do
    allow(Catalog::TitleWriter).to receive(:call).and_return({ titles: [], keywords: nil, warnings: [], research: {} })
    post "/api/catalog_products/#{product.id}/titles", headers: auth_headers(admin), as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(product.reload.titles).to eq([ "curto" ])
  end
end
