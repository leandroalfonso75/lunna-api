require "rails_helper"

# Imagens inéditas (14/12/2026): referência só para o produto; variedade; evitar a proposta reprovada; quase-cópia reprova.
RSpec.describe Catalog::Images::Gallery do
  let(:product) { create(:company).catalog_products.create!(kind: "simple", source: "lunna", name: "Presilha estrela") }

  it "pede cena nova, com direção sorteada, e leva o que evitar" do
    txt = described_class.prompt(product, "uso", avoid: "Em uso; luz de janela", seed: 3)
    expect(txt).to include("INÉDITA", "NÃO copie das fotos anexadas o cenário", "Direção desta imagem:", "EVITE a proposta desta imagem reprovada", "luz de janela")
    expect(described_class.prompt(product, "uso", seed: 1)).not_to include("EVITE")
  end

  it "capa gerada pela IA é opcional (o padrão segue sendo o recorte)" do
    expect(described_class::SCENES).to have_key("capa_ia")
    expect(described_class::DEFAULT_SCENES).not_to include("capa_ia")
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
