require "rails_helper"

RSpec.describe "Lançar estoque no Lunna (14/12/2026)", type: :request do
  let(:company) { create(:company) }
  let!(:account) { create(:ml_account, company: company, cost_source: "lunna") }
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
    expect(Olist::UnitCost.for_skus(company, [ "PRES" ], account: account)["PRES"].value).to eq(3.5)
  end

  it "entrada sem custo é recusada; empresa com estoque do ERP não lança no Lunna" do
    post "/api/catalog_products/#{product.id}/stock_movements", params: { kind: "E", quantity: 1 }, headers: auth_headers(admin), as: :json
    expect(response.parsed_body["errors"].join).to include("obrigatório na entrada")
    account.update!(cost_source: "erp")
    post "/api/catalog_products/#{product.id}/stock_movements", params: { kind: "S", quantity: 1 }, headers: auth_headers(admin), as: :json
    expect(response.parsed_body["errors"].join).to include("vem do ERP")
  end
end

RSpec.describe Stock::SalesDeduction do
  let(:company) { create(:company) }
  let!(:account) { create(:ml_account, company: company, cost_source: "lunna") }
  let!(:pres) { company.catalog_products.create!(kind: "simple", source: "lunna", name: "Presilha", sku: "PRES") }
  let!(:kit) { company.catalog_products.create!(kind: "kit", source: "lunna", name: "Kit 4 presilhas", sku: "KIT4", kit_components: [ { "sku" => "PRES", "quantity" => 4 } ]) }

  before { Stock::Record.call(pres, { kind: "E", quantity: 20, unit_cost: 2 }) }

  def order!(id, status, sku, qty)
    MlOrder.create!(order_id: id, ml_account_id: account.id, status: status, date_created: Time.current)
    MlOrderItem.create!(order_id: id, item_id: "MLB#{id}", quantity: qty, sku: sku)
  end

  it "venda paga de kit baixa N × quantidade do componente, uma vez só; cancelada estorna" do
    order!(1, "paid", "KIT4", 2)
    described_class.call(account, [ 1 ])
    described_class.call(account, [ 1 ]) # sincronizou de novo: não baixa outra vez
    expect(pres.reload.initial_stock).to eq(12.0)

    MlOrder.find(1).update!(status: "cancelled")
    described_class.call(account, [ 1 ])
    described_class.call(account, [ 1 ])
    expect(pres.reload.initial_stock).to eq(20.0)
    expect(pres.stock_movements.pluck(:origin)).to match_array(%w[manual venda estorno])
  end

  it "conta no modo ERP não baixa nada" do
    account.update!(cost_source: "erp")
    order!(2, "paid", "PRES", 3)
    expect(described_class.call(account, [ 2 ])).to eq(0)
    expect(pres.reload.initial_stock).to eq(20.0)
  end
end

