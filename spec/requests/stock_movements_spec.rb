require "rails_helper"

RSpec.describe "Lançar estoque no Lunna (14/12/2026)", type: :request do
  let(:company) { create(:company, cost_source: "lunna") }
  let(:admin) { create(:user, :admin, company: company) }
  let(:product) { company.catalog_products.create!(kind: "simple", source: "lunna", name: "Presilha", sku: "PRES", price: 9.9, initial_stock: 4, cost_price: 2) }

  it "entrada e saída atualizam saldo e custo PEPS do produto; o estoque que já existia vira saldo inicial" do
    post "/api/catalog_products/#{product.id}/stock_movements", params: { kind: "E", quantity: 10, unit_cost: "3,50", note: "NF 123" },
                                                              headers: auth_headers(admin), as: :json
    expect(response).to have_http_status(:created)
    post "/api/catalog_products/#{product.id}/stock_movements", params: { kind: "S", quantity: 6 }, headers: auth_headers(admin), as: :json
    slot = response.parsed_body["slots"].first
    expect(slot["balance"]).to eq(8.0)
    expect(slot["unit_cost"]).to eq(3.5) # as 4 do saldo inicial (R$ 2) saíram primeiro
    expect(slot["movements"].map { |m| m["kind"] }).to eq(%w[S E B])
    expect(product.reload).to have_attributes(initial_stock: 8.0, cost_price: 3.5)
    expect(Olist::UnitCost.for_skus(company, [ "PRES" ])["PRES"].value).to eq(3.5)
  end

  it "entrada sem custo é recusada; empresa com estoque do ERP não lança no Lunna" do
    post "/api/catalog_products/#{product.id}/stock_movements", params: { kind: "E", quantity: 1 }, headers: auth_headers(admin), as: :json
    expect(response.parsed_body["errors"].join).to include("obrigatório na entrada")
    company.update!(cost_source: "erp")
    post "/api/catalog_products/#{product.id}/stock_movements", params: { kind: "S", quantity: 1 }, headers: auth_headers(admin), as: :json
    expect(response.parsed_body["errors"].join).to include("vem do ERP")
  end
end
