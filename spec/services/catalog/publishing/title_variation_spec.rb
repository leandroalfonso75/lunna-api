require "rails_helper"

# 16/12/2026: título com o nome de uma variação (ex.: replicado de um anúncio de uma variação só) sai igual em todas.
RSpec.describe "Título que cita uma variação" do
  let(:company) { create(:company) }
  let(:product) do
    company.catalog_products.create!(kind: "variations", source: "lunna", name: "Stick", variation_axes: [ "Tom" ],
      variations: [ { "key" => "a", "sku" => "S-39", "attrs" => { "Tom" => "BR39 - Rosado Quente" } }, { "key" => "b", "sku" => "S-44", "attrs" => { "Tom" => "BR44 - Oliva Neutro" } } ])
  end
  let(:pub) { company.catalog_publications.create!(catalog_product: product, channel: "mercado_livre", data: { "listings" => [] }) }

  it "a conferência aponta o título que cita a variação (nome ou código)" do
    ctx = Catalog::Publishing::Context.new(product, pub)
    expect(Catalog::Publishing::Checks.variation_in_title("Base Stick Boca Rosa Corretivo Br39 - Rosado Quente", ctx)).to eq("BR39 - Rosado Quente")
    expect(Catalog::Publishing::Checks.variation_in_title("Base Stick br44 alta cobertura", ctx)).to eq("BR44 - Oliva Neutro")
    expect(Catalog::Publishing::Checks.variation_in_title("Base Stick Boca Rosa 3 em 1 Fps 30", ctx)).to be_nil
  end

  it "ao replicar, tira a variação do título" do
    rep = Catalog::Publishing::Replicate.allocate
    expect(rep.send(:title_without_variation, "Base Stick Boca Rosa Corretivo Br39 - Rosado Quente", product)).to eq("Base Stick Boca Rosa Corretivo")
    expect(rep.send(:title_without_variation, "Base Stick Boca Rosa Corretivo", product)).to eq("Base Stick Boca Rosa Corretivo")
  end
end

RSpec.describe Catalog::Publishing::MlPayload, "atributo com o valor de uma variação" do
  let(:company) { create(:company) }
  let(:product) do
    company.catalog_products.create!(kind: "variations", source: "lunna", name: "Stick", variation_axes: [ "Tom" ],
      variations: [ { "key" => "a", "sku" => "S-39", "attrs" => { "Tom" => "BR39 - Rosado Quente" } }, { "key" => "b", "sku" => "S-44", "attrs" => { "Tom" => "BR44 - Oliva Neutro" } } ])
  end

  it "FOUNDATION_TONE copiado de um anúncio da BR39 vai com o tom de cada variação (não BR39 em todas)" do
    pub = company.catalog_publications.create!(catalog_product: product, channel: "mercado_livre",
      data: { "listings" => [ { "key" => "x", "title" => "Base Stick", "price" => 49.9, "type" => "classico" } ], "variation_attributes" => { "Tom" => "COLOR" },
              "ml_attributes" => { "FOUNDATION_TONE" => { "value_name" => "BR39 - Rosado Quente", "value_id" => "123" }, "LINE" => { "value_name" => "Stick Pele" } } })
    ctx = Catalog::Publishing::Context.new(product, pub)
    bodies = described_class.bodies(pub, ctx, pub.listings.first, user_products: true, pictures: ->(_k) { [] })
    tones = bodies.map { |b| b[:body][:attributes].find { |a| a[:id] == "FOUNDATION_TONE" } }
    expect(tones).to eq([ { id: "FOUNDATION_TONE", value_id: "123", value_name: "BR39 - Rosado Quente" }, { id: "FOUNDATION_TONE", value_name: "BR44 - Oliva Neutro" } ])
    expect(bodies.last[:body][:attributes]).to include({ id: "LINE", value_name: "Stick Pele" })
  end
end
