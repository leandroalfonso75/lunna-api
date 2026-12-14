require "rails_helper"

# Imagens inéditas (14/12/2026): referência só para o produto; variedade; evitar a proposta reprovada; quase-cópia reprova.
RSpec.describe Catalog::Images::Gallery do
  let(:product) { create(:company).catalog_products.create!(kind: "simple", source: "lunna", name: "Presilha estrela") }

  it "pede cena nova, com direção sorteada, e leva o que evitar" do
    txt = described_class.prompt(product, "uso", avoid: "Em uso; luz de janela", seed: 3)
    expect(txt).to include("INÉDITA", "NÃO copie das fotos anexadas o cenário", "Direção desta imagem:", "EVITE a proposta desta imagem reprovada", "luz de janela")
    expect(described_class.prompt(product, "uso", seed: 1)).not_to include("EVITE")
  end

  it "pessoas diferentes em cada imagem da galeria" do
    used = []
    5.times { used << described_class.person(used) }
    expect(used.uniq.size).to eq(5)
    expect(described_class.prompt(product, "uso", person: "ruiva de cabelo cacheado")).to include("nesta imagem, a pessoa é: ruiva de cabelo cacheado")
  end

  it "capa e fundo branco gerados pela IA são o padrão (o recorte virou opção) e a galeria para em 10" do
    expect(described_class::DEFAULT_SCENES.first(3)).to eq(%w[capa_ia branco_ia branco_ia_2])
    expect(described_class::MAX_GALLERY).to eq(10)
  end
end

RSpec.describe Catalog::Images::Checker do
  it "reprova quase-cópia da referência mesmo com o produto certo" do
    router = double(json: [ { "aprovada" => true, "copia_da_referencia" => true, "motivo" => "produto igual" }, 0.01 ])
    ref = Struct.new(:data_url, :data).new("data:image/png;base64,eA==", "x")
    r = described_class.new(router, "m").call(ref, "y", "image/png")
    expect(r.approved).to be(false)
    expect(r.check["motivo"]).to include("quase igual à foto de referência")
  end
end

RSpec.describe Catalog::Images::ArtAi do
  let(:page) { { "template" => "cards", "title" => "Fecho tic tac firme", "subtitle" => "20 presilhas de 3 cm", "items" => [ { "title" => "Metal", "text" => "não enferruja" } ] } }

  it "pede o texto exato e proíbe o molde genérico" do
    product = create(:company).catalog_products.create!(kind: "simple", source: "lunna", name: "Presilha")
    txt = described_class.prompt(product, page, "tipografia", note: "fundo rosa")
    expect(txt).to include("- Fecho tic tac firme", "- 20 presilhas de 3 cm", "- Metal", "- não enferruja", "PROIBIDO: cartões", "fundo rosa")
    expect(described_class.approach_for({ "template" => "measures" }, 0)).to eq("medidas")
  end

  it "confere os textos da arte" do
    router = double(json: [ { "faltando" => [], "com_erro" => [ "Fecho tic tak" ], "ok" => false, "motivo" => "letra trocada" }, 0.01 ])
    ok, check, = described_class.check_texts(router, "m", "x", "image/png", described_class.texts(page))
    expect(ok).to be(false)
    expect(check["com_erro"]).to eq([ "Fecho tic tak" ])
  end
end

RSpec.describe Catalog::Publishing::Category do
  it "sugere categorias com o caminho completo" do
    client = double(domain_discovery: [ { "category_id" => "MLB1", "category_name" => "Presilhas", "domain_name" => "Presilhas" } ],
                    category: { "path_from_root" => [ { "name" => "Beleza e Cuidado Pessoal" }, { "name" => "Cabelos" }, { "name" => "Presilhas" } ] })
    expect(described_class.suggest(client, "presilha").first[:path]).to eq("Beleza e Cuidado Pessoal › Cabelos › Presilhas")
  end
end

RSpec.describe Catalog::Images::Generator do
  it "Excluir e gerar nova também troca de pessoa: evita as pessoas que já estão na galeria" do
    product = create(:company).catalog_products.create!(kind: "simple", source: "lunna", name: "Presilha")
    people = Catalog::Images::Gallery::PEOPLE
    people.first(people.size - 1).each_with_index do |p, i|
      product.assets.create!(kind: "foto", origin: "ia", scene: "uso", mime: "image/png", data: "x", position: i + 1, check: { "pessoa" => p })
    end
    expect(described_class.new(product, user: nil).send(:next_person)).to eq(people.last)
  end
end
