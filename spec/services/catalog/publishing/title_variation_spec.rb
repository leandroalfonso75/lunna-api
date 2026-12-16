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
