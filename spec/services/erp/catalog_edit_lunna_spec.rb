require "rails_helper"

# Produto criado no Lunna com a mesma ficha/editor dos do ERP (11/12/2026): salva só no Lunna, estoque e custo editáveis.
RSpec.describe Erp::CatalogEdit do
  let(:company) { create(:company) }
  let(:product) { company.catalog_products.create!(kind: "simple", name: "Máscara", sku: "SKU-1", price: 49.9, source: "lunna") }

  it "salva campos, estoque e custo só no Lunna, sem marcar ajustes do ERP" do
    r = described_class.new(company, user: nil).call(product, { "fields" => { "name" => "Máscara 2", "initial_stock" => "12", "cost_price" => "35,08" } }, mode: "lunna")
    expect(r.product).to have_attributes(name: "Máscara 2")
    expect(r.product.initial_stock.to_f).to eq(12.0)
    expect(r.product.cost_price.to_f).to eq(35.08)
    expect(r.product.local_overrides).to eq({})
  end

  it "não deixa salvar no ERP um produto que ainda não está lá" do
    expect { described_class.new(company, user: nil).call(product, { "fields" => { "name" => "X" } }, mode: "erp") }
      .to raise_error(Erp::CatalogEdit::Invalid, /ainda não está no ERP/)
  end
end
