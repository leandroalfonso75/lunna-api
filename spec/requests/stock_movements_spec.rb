require "rails_helper"

# Custo e estoque no Lunna (14/12/2026): cada conta cuida do seu estoque; "Controle de estoque único" no produto.
RSpec.describe "Lançar estoque no Lunna", type: :request do
  let(:company) { create(:company) }
  let(:admin) { create(:user, :admin, company: company) }
  let!(:conta_a) { create(:ml_account, company: company, nickname: "CONTA_A", cost_source: "lunna") }
  let!(:conta_b) { create(:ml_account, company: company, nickname: "CONTA_B", cost_source: "lunna") }
  let(:product) { company.catalog_products.create!(kind: "simple", source: "lunna", name: "Presilha", sku: "PRES", price: 9.9, initial_stock: 4, cost_price: 2) }

  def lancar(attrs) = post("/api/catalog_products/#{product.id}/stock_movements", params: attrs, headers: auth_headers(admin), as: :json)

  it "entrada e saída por conta: saldo e custo PEPS de cada conta; o estoque que já existia vira saldo inicial" do
    lancar(kind: "E", quantity: 10, unit_cost: "3,50", note: "NF 123", ml_account_id: conta_a.id)
    expect(response).to have_http_status(:created)
    lancar(kind: "S", quantity: 6, ml_account_id: conta_a.id)
    lancar(kind: "E", quantity: 5, unit_cost: 9, ml_account_id: conta_b.id)
    ledgers = response.parsed_body["ledgers"].index_by { |l| l["ml_account_id"] }
    a = ledgers[conta_a.id]["slots"].first
    expect(a["balance"]).to eq(8.0)
    expect(a["unit_cost"]).to eq(3.5) # as 4 do saldo inicial (R$ 2) saíram primeiro
    expect(a["movements"].map { |m| m["kind"] }).to eq(%w[S E B])
    expect(ledgers[conta_b.id]["slots"].first["balance"]).to eq(5.0) # estoque separado
    expect(Olist::UnitCost.for_skus(company, [ "PRES" ], account: conta_a)["PRES"].value).to eq(3.5)
    expect(Olist::UnitCost.for_skus(company, [ "PRES" ], account: conta_b)["PRES"].value).to eq(9.0)
  end

  it "pede a conta; entrada sem custo é recusada; conta no modo ERP não lança no Lunna" do
    lancar(kind: "E", quantity: 1)
    expect(response.parsed_body["errors"].join).to include("Escolha a conta")
    lancar(kind: "E", quantity: 1, ml_account_id: conta_a.id)
    expect(response.parsed_body["errors"].join).to include("obrigatório na entrada")
    conta_a.update!(cost_source: "erp")
    lancar(kind: "S", quantity: 1, ml_account_id: conta_a.id)
    expect(response.parsed_body["errors"].join).to include("usa o estoque do ERP")
  end

  it "controle de estoque único pelo Lunna: um razão só, para todas as contas" do
    patch "/api/catalog_products/#{product.id}/stock_control", params: { stock_unified: true, stock_unified_source: "lunna" }, headers: auth_headers(admin), as: :json
    expect(response.parsed_body["ledgers"].map { |l| l["ml_account_id"] }).to eq([ nil ])
    lancar(kind: "E", quantity: 10, unit_cost: 3)
    expect(product.reload.initial_stock).to eq(14.0) # 4 do saldo inicial + 10
    erp_account = create(:ml_account, company: company, cost_source: "erp")
    expect(Olist::UnitCost.for_skus(company, [ "PRES" ], account: erp_account)["PRES"].value).to eq(2.0) # PEPS: o saldo inicial ainda tem 4
  end
end

RSpec.describe Stock::SalesDeduction do
  let(:company) { create(:company) }
  let!(:account) { create(:ml_account, company: company, cost_source: "lunna") }
  let!(:pres) { company.catalog_products.create!(kind: "simple", source: "lunna", name: "Presilha", sku: "PRES") }
  let!(:kit) { company.catalog_products.create!(kind: "kit", source: "lunna", name: "Kit 4 presilhas", sku: "KIT4", kit_components: [ { "sku" => "PRES", "quantity" => 4 } ]) }

  before { Stock::Record.call(pres, { kind: "E", quantity: 20, unit_cost: 2, ml_account_id: account.id }) }

  def order!(id, status, sku, qty, acc = account)
    MlOrder.create!(order_id: id, ml_account_id: acc.id, status: status, date_created: Time.current)
    MlOrderItem.create!(order_id: id, item_id: "MLB#{id}", quantity: qty, sku: sku)
  end
  def balance(acc = account) = Stock::Ledger.fifo(pres.reload, nil, acc&.id).balance

  it "venda paga de kit baixa N × quantidade do componente, uma vez só; cancelada estorna" do
    order!(1, "paid", "KIT4", 2)
    described_class.call(account, [ 1 ])
    described_class.call(account, [ 1 ])
    expect(balance).to eq(12.0)

    MlOrder.find(1).update!(status: "cancelled")
    described_class.call(account, [ 1 ])
    described_class.call(account, [ 1 ])
    expect(balance).to eq(20.0)
  end

  it "devolução recebida volta ao estoque uma vez; cancelamento depois não estorna de novo" do
    order!(3, "paid", "PRES", 3)
    described_class.call(account, [ 3 ])
    expect(balance).to eq(17.0)
    2.times { described_class.new(account).returns([ 3 ]) }
    expect(balance).to eq(20.0)
    MlOrder.find(3).update!(status: "cancelled")
    described_class.call(account, [ 3 ])
    expect(balance).to eq(20.0)
    expect(pres.stock_movements.pluck(:origin)).to match_array(%w[manual venda devolucao])
  end

  it "conta no modo ERP não baixa nada; com controle único pelo Lunna, baixa no razão único" do
    erp = create(:ml_account, company: company, cost_source: "erp")
    order!(2, "paid", "PRES", 3, erp)
    expect(described_class.call(erp, [ 2 ])).to eq(0)

    pres.update!(stock_unified: true, stock_unified_source: "lunna")
    Stock::Record.call(pres, { kind: "E", quantity: 10, unit_cost: 2 })
    described_class.call(erp, [ 2 ])
    expect(balance(nil)).to eq(7.0)
  end
end

RSpec.describe Painel::StockQuery do
  it "Estoque › Depósito: estoque por conta, produto do Lunna fora do ERP e selo de controle único (14/12/2026)" do
    company = create(:company)
    erp = create(:ml_account, company: company, nickname: "A_ERP", cost_source: "erp")
    lun = create(:ml_account, company: company, nickname: "B_LUNNA", cost_source: "lunna")
    p = company.catalog_products.create!(kind: "simple", source: "lunna", name: "Presilha", sku: "PRES")
    Stock::Record.call(p, { kind: "E", quantity: 7, unit_cost: 2, ml_account_id: lun.id })
    r = described_class.depot(erp, ActionController::Parameters.new({}))
    expect(r[:accounts].map { |a| a[:nickname] }).to eq(%w[A_ERP B_LUNNA])
    row = r[:rows].find { |x| x[:sku] == "PRES" }
    expect(row[:by_account]).to eq(erp.id => 0.0, lun.id => 7.0)
    expect(row[:unified]).to be_nil
  end
end
