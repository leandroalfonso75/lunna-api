require "rails_helper"

# "Montar envio Full" (16/12/2026): sugestão por variação a partir das vendas e do estoque; só leitura.
RSpec.describe "POST /api/full_plan", type: :request do
  let(:company) { create(:company) }
  let(:admin) { create(:user, :admin, company: company) }
  let(:account) { create(:ml_account, company: company) }

  def item(id, sku, family: "FAM1", logistic: "xd_drop_off", qty: 0, status: "active")
    MlItem.create!(ml_account: account, seller_id: account.seller_id, item_id: id, title: "Stick #{sku}", sku: sku, family_id: family, family_name: "Stick", logistic_type: logistic,
                   available_quantity: qty, status: status, price: 49.9)
  end

  def sale(order_id, item_id, sku, qty, days_ago)
    MlOrder.create!(order_id: order_id, ml_account: account, status: "paid", date_created: days_ago.days.ago, total_amount: 50, paid_amount: 50,
                    buyer_nickname: "C", payload: {})
    MlOrderItem.create!(order_id: order_id, item_id: item_id, sku: sku, title: "x", quantity: qty, unit_price: 50, sale_fee: 5)
  end

  def erp(sku, avail)
    create(:olist_product, company: company, sku: sku, cost_price: 10, status: "A", kind: "S").update_columns(stock_available: avail)
  end

  before do
    item("MLB1", "S-A"); item("MLB2", "S-B"); item("MLB3", "S-C"); item("MLB4", "S-D", logistic: "fulfillment", qty: 5)
    item("MLB9", "S-Z", status: "closed")
    sale(1, "MLB1", "S-A", 9, 5)   # 9 em 30 d -> 0,3/dia -> 9 em 30 dias
    sale(2, "MLB2", "S-B", 6, 10)  # 6 em 30 d -> meta 6, ERP só 2 -> envia 2, falta 4
    sale(3, "MLB4", "S-D", 9, 3)   # meta 9 − 5 no Full = 4
    erp("S-A", 50); erp("S-B", 2); erp("S-C", 7); erp("S-D", 10)
  end

  it "a família inteira entra (sem o encerrado); meta = ritmo × dias − Full, limitada ao estoque; sem venda: 1 unidade se pedido" do
    post "/api/full_plan", params: { account_id: account.id, item_ids: [ "MLB1" ], cover_days: 30, base_days: 30, zero_sales: "one" }, headers: auth_headers(admin), as: :json
    expect(response).to have_http_status(:ok)
    rows = json["rows"].to_h { |r| [ r["sku"], r.slice("send", "missing", "full_stock", "available", "tags") ] }
    expect(rows.keys).to contain_exactly("S-A", "S-B", "S-C", "S-D")
    expect(rows["S-A"]).to include("send" => 9, "missing" => 0)
    expect(rows["S-B"]).to include("send" => 2, "missing" => 4)
    expect(rows["S-B"]["tags"]).to include("enviar", "falta")
    expect(rows["S-C"]).to include("send" => 1, "missing" => 0) # sem venda, com estoque: 1 unidade
    expect(rows["S-C"]["tags"]).to include("sem_venda")
    expect(rows["S-D"]).to include("send" => 4, "full_stock" => 5)
    expect(json["summary"]).to include("units" => 16, "variations" => 4, "missing" => 4, "value" => 160.0)

    post "/api/full_plan", params: { account_id: account.id, item_ids: [ "MLB1" ], zero_sales: "skip", cover_days: 15 }, headers: auth_headers(admin), as: :json
    rows = json["rows"].to_h { |r| [ r["sku"], r["send"] ] }
    expect(rows).to include("S-C" => 0, "S-A" => 5) # 0,3/dia × 15 = 4,5 -> 5
  end

  it "desconta o que está a caminho do Full (envios registrados e ainda não recebidos)" do
    account.ml_full_inbounds.create!(sent_at: 2.days.ago, lines: [ { "item_id" => "MLB1", "quantity" => 5, "received" => 1 },
                                                                   { "item_id" => "MLB4", "quantity" => 10, "received" => 0 } ])
    account.ml_full_inbounds.create!(sent_at: 9.days.ago, status: "recebido", lines: [ { "item_id" => "MLB2", "quantity" => 6, "received" => 6 } ])
    post "/api/full_plan", params: { account_id: account.id, item_ids: [ "MLB1" ] }, headers: auth_headers(admin), as: :json
    rows = json["rows"].to_h { |r| [ r["sku"], r.slice("send", "missing", "in_transit", "tags") ] }
    expect(rows["S-A"]).to include("in_transit" => 4, "send" => 5) # meta 9 − 4 a caminho
    expect(rows["S-A"]["tags"]).to include("a_caminho")
    expect(rows["S-D"]).to include("in_transit" => 10, "send" => 0, "missing" => 0) # 9 − 5 no Full − 10 a caminho: nada
    expect(rows["S-B"]).to include("in_transit" => 0, "send" => 2) # envio recebido não conta

    get "/api/full_plan/candidates", params: { account_id: account.id }, headers: auth_headers(admin)
    expect(json["candidates"].first).to include("in_transit" => 14, "suggested" => 7) # mesma família: a caminho 4 + 10; enviar S-A 5 + S-B 2
  end

  it "planilhas: o envio com as quantidades ajustadas e a lista de compra" do
    rows = [ { item_id: "MLB1", sku: "S-A", title: "Stick A", send: 3, missing: 0, unit_cost: 10 }, { item_id: "MLB2", sku: "S-B", title: "Stick B", send: 0, missing: 4, unit_cost: 10 } ]
    post "/api/full_plan/sheet", params: { account_id: account.id, kind: "envio", rows: rows }, headers: auth_headers(admin), as: :json
    sheet = Catalog::Xlsx.read(response.body)
    expect(sheet[1]).to eq([ "S-A", "MLB1", "Stick A", "3" ])
    expect(sheet.size).to eq(3) # cabeçalho, 1 linha, total
    post "/api/full_plan/sheet", params: { account_id: account.id, kind: "compra", rows: rows }, headers: auth_headers(admin), as: :json
    expect(Catalog::Xlsx.read(response.body)[1].first(3)).to eq([ "S-B", "Stick B", "4" ])
  end
end

RSpec.describe "GET /api/full_plan/search", type: :request do
  let(:company) { create(:company) }
  let(:admin) { create(:user, :admin, company: company) }
  let(:account) { create(:ml_account, company: company) }

  it "acha pelo SKU, título ou número; um resultado por grupo de variações" do
    %w[A B C].each_with_index { |s, i| MlItem.create!(ml_account: account, seller_id: account.seller_id, item_id: "MLB#{i + 1}", title: "Stick #{s}", sku: "S-#{s}", family_id: "FAM", family_name: "Stick Boca", status: "active", price: 1) }
    MlItem.create!(ml_account: account, seller_id: account.seller_id, item_id: "MLB9", title: "Escova", sku: "ESC-1", status: "active", price: 1)
    get "/api/full_plan/search", params: { account_id: account.id, q: "stick" }, headers: auth_headers(admin)
    expect(json["results"].size).to eq(1)
    expect(json["results"].first).to include("title" => "Stick Boca", "variations" => 3)
    get "/api/full_plan/search", params: { account_id: account.id, q: "FAM" }, headers: auth_headers(admin)
    expect(json["results"].first["family_id"]).to eq("FAM")
    get "/api/full_plan/search", params: { account_id: account.id, q: "ESC-1" }, headers: auth_headers(admin)
    expect(json["results"].map { |r| r["item_id"] }).to eq([ "MLB9" ])
  end
end

RSpec.describe "GET /api/full_plan/candidates", type: :request do
  let(:company) { create(:company) }
  let(:admin) { create(:user, :admin, company: company) }
  let(:account) { create(:ml_account, company: company) }

  it "lista só os anúncios com sugestão de envio, um por grupo de variações, do maior para o menor" do
    mk = ->(id, sku, fam) { MlItem.create!(ml_account: account, seller_id: account.seller_id, item_id: id, title: "T #{sku}", sku: sku, family_id: fam, family_name: "Grupo #{fam}", status: "active", price: 1) }
    mk.("MLB1", "A1", "F1"); mk.("MLB2", "A2", "F1"); mk.("MLB3", "B1", "F2"); mk.("MLB4", "C1", nil)
    [ [ 1, "MLB1", "A1", 12 ], [ 2, "MLB2", "A2", 3 ], [ 3, "MLB3", "B1", 30 ] ].each do |oid, item, sku, q|
      MlOrder.create!(order_id: oid, ml_account: account, status: "paid", date_created: 3.days.ago, total_amount: 1, paid_amount: 1, buyer_nickname: "C", payload: {})
      MlOrderItem.create!(order_id: oid, item_id: item, sku: sku, title: "x", quantity: q, unit_price: 1, sale_fee: 0)
    end
    { "A1" => 50, "A2" => 50, "B1" => 50, "C1" => 50 }.each { |s, q| create(:olist_product, company: company, sku: s, cost_price: 1, status: "A", kind: "S").update_columns(stock_available: q) }
    get "/api/full_plan/candidates", params: { account_id: account.id }, headers: auth_headers(admin)
    list = json["candidates"]
    expect(list.map { |c| [ c["family_id"], c["suggested"], c["variations"] ] }).to eq([ [ "F2", 30, 1 ], [ "F1", 15, 2 ] ]) # C1 sem venda fica de fora
  end
end
