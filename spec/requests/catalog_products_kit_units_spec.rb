require "rails_helper"

# Kit de 1 produto com várias unidades e produtos criados no Lunna na busca de SKU (13/12/2026).
RSpec.describe "Kit com produto do Lunna", type: :request do
  let(:company) { create(:company) }
  let(:member) { create(:user, company: company) }
  let!(:presilha) { company.catalog_products.create!(kind: "simple", source: "lunna", status: "pronto", name: "Presilha de cabelo", sku: "MO-PRESILHA", price: 9.9, cost_price: 3) }
  let!(:kit) { company.catalog_products.create!(kind: "kit", source: "lunna", name: "Kit presilhas", kit_components: [ { "sku" => "MO-PRESILHA", "quantity" => 4 } ]) }

  it "a busca de SKU do kit encontra o produto criado no Lunna (e não o próprio kit)" do
    get "/api/catalog_products/sku_search", params: { q: "presilha", exclude: kit.id }, headers: auth_headers(member)
    items = response.parsed_body["items"]
    expect(items.map { |i| i["sku"] }).to eq([ "MO-PRESILHA" ])
    expect(items.first).to include("source" => "lunna", "name" => "Presilha de cabelo", "cost" => 3.0)
  end

  it "a IA recebe a composição: 4 unidades do mesmo produto" do
    text = Catalog::AiDraft.allocate.tap { |d| d.instance_variable_set(:@product, kit) }.send(:kit_composition_text)
    expect(text).to include("4 unidades do mesmo produto", "Kit 4")
  end

  it "a exportação avisa que o componente ainda não está no ERP" do
    create(:olist_connection, company: company)
    fake = Class.new { def products(_) = { "itens" => [] } }.new
    r = Erp::OlistProductExport.new(company, user: nil, client: fake).preview(kit.tap { |k| k.update!(sku: "KIT-PRES-4") })
    expect(r.preview[:sends].join).to include("4 × MO-PRESILHA")
    expect(r.preview[:warnings].join).to include("Exporte primeiro para o ERP: MO-PRESILHA")
  end
end
