require "rails_helper"

# O título nunca cita uma variação (18/12/2026): uma regra para Criar Produto, Refazer títulos, Anunciar e replicar.
RSpec.describe Catalog::TitleVariation do
  let(:company) { create(:company) }

  def product(values, axis: "Tom", **over)
    company.catalog_products.create!({ kind: "variations", name: "Pó Compacto Translúcido Boca Rosa 9g", brand: "Boca Rosa", variation_axes: [ axis ],
                                       variations: values.map { |v| { "attrs" => { axis => v } } } }.merge(over))
  end

  it "acha e tira o valor, sem acento nem maiúsculas, com o 'Tom' da frente; a marca não conta" do
    po = product(%w[Cuzcuz Cocada Jujuba Rosa])
    expect(described_class.in_product(po, "PÓ COMPACTO BOCA ROSA JUJUBA 9G")).to eq("Jujuba")
    expect(described_class.in_product(po, "Pó Compacto Translúcido Boca Rosa 9g")).to be_nil
    expect(described_class.in_product(po, "Pó Compacto Boca Rosa Tom Rosa")).to eq("Rosa")
    expect(described_class.strip(po, "Pó Compacto Translúcido Boca Rosa 9g Tom Jujuba")).to eq("Pó Compacto Translúcido Boca Rosa 9g")
    expect(described_class.strip(po, "Pó Compacto Boca Rosa 9g - Cocada")).to eq("Pó Compacto Boca Rosa 9g")
  end

  it "valor composto: o código e cada parte também contam" do
    stick = product([ "BR39 - Rosado Quente", "BR19 - Rosado Neutro" ])
    expect(described_class.in_product(stick, "Stick Boca Rosa BR39 Bastão")).to eq("BR39 - Rosado Quente")
    expect(described_class.strip(stick, "Stick Boca Rosa Rosado Neutro Bastão")).to eq("Stick Boca Rosa Bastão")
  end

  it "com uma variação só, ou palavra parecida, não mexe" do
    expect(described_class.in_product(product(%w[Jujuba]), "Pó Jujuba")).to be_nil
    expect(described_class.in_product(product(%w[Azul Verde]), "Capa Azulada")).to be_nil
  end

  it "sugestões antigas com variação não preenchem o Anunciar" do
    po = product(%w[Cuzcuz Cocada Jujuba], titles: [ "Pó Compacto Translúcido Boca Rosa 9g Tom Jujuba" ], seo_title: "Pó Compacto Translúcido Boca Rosa 9g - Tom Jujuba")
    expect(po.unused_titles).to be_empty
    expect(Catalog::Publishing::Prefill.call(po)["listings"].first["title"]).to eq("Pó Compacto Translúcido Boca Rosa 9g")
  end
end
