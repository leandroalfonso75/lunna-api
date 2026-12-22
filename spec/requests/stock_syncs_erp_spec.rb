require "rails_helper"

# Estoque do ERP no anúncio do Mercado Livre (22/12/2026): conta sem a integração do Olist recebe do Lunna o disponível
# do ERP, menos as vendas ainda sem nota de saída no ERP. O ML é dublê.
RSpec.describe "/api/stock_sync (ERP)", type: :request do
  include ActiveJob::TestHelper

  let(:company) { create(:company) }
  let(:admin) { create(:user, :admin, company: company) }
  let(:account) { create(:ml_account, company: company, nickname: "LOJA_B", stock_sync_enabled: true) }
  let(:olist_account) { create(:ml_account, company: company, nickname: "LOJA_A") } # a ligada ao Olist: nunca mexe
  let(:ml) { instance_double(Ml::Client) }
  let!(:batom) { create(:olist_product, company: company, olist_id: 1, sku: "BATOM", stock_available: 5) }
  let!(:pincel) { create(:olist_product, company: company, olist_id: 2, sku: "PINCEL", stock_available: 7) }
  let!(:kit) do
    create(:olist_product, company: company, olist_id: 3, sku: "KIT-BP", kind: "K", stock_available: 0,
                          kit_components: [ { "id" => 1, "sku" => "BATOM", "quantity" => 2 }, { "id" => 2, "sku" => "PINCEL", "quantity" => 1 } ])
  end
  let!(:sem_estoque) { create(:olist_product, company: company, olist_id: 4, sku: "BASE", stock_available: -1) }

  def item(id, sku, qty, status: "active", sub: [], logistic: "xd_drop_off", acc: account)
    create(:ml_item, ml_account: acc, item_id: id, sku: sku, available_quantity: qty, status: status, sub_status: sub, logistic_type: logistic)
  end

  def sale(order_id, sku, qty, acc: account, status: "paid", at: 1.day.ago)
    MlOrder.create!(order_id: order_id, ml_account: acc, status: status, date_created: at, total_amount: 10)
    MlOrderItem.create!(order_id: order_id, item_id: "MLB-V#{order_id}", sku: sku, quantity: qty)
  end

  before do
    allow_any_instance_of(Stock::MlSync).to receive(:client).and_return(ml)
    allow(ml).to receive(:update_item)
    allow(Stock::MlSync).to receive(:writes_blocked?).and_return(false)
    item("MLB1", "BATOM", 20)
    item("MLB2", "KIT-BP", 9)
    item("MLB3", "BASE", 47)
    item("MLB4", "PINCEL", 0, status: "paused", sub: [ "out_of_stock" ])
    item("MLB5", "PINCEL", 3, status: "paused") # pausado à mão: nunca
    item("MLB6", "BATOM", 30, logistic: "fulfillment") # Full: nunca
    item("MLB7", "BATOM", 99, acc: olist_account)
  end

  it "desligado: nada do ERP; a prévia mostra o que mudaria ao incluir" do
    get "/api/stock_sync", params: { account_id: account.id }, headers: auth_headers(admin)

    expect(json).to include("erp" => false, "listings" => 0, "plan" => [])
    expect(json["erp_preview"]).to contain_exactly(
      include("item_id" => "MLB1", "current" => 20, "target" => 5, "source" => "erp"),
      include("item_id" => "MLB2", "current" => 9, "target" => 2), # min(5 ÷ 2, 7 ÷ 1) = 2
      include("item_id" => "MLB3", "current" => 47, "target" => 0) # negativo vai como 0
    )
    expect(json["reactivate_preview"]).to be_nil
  end

  it "incluir grava na hora; vendas sem nota no ERP são descontadas; com nota, não" do
    sale(11, "BATOM", 1)                     # sem nota: desconta 1 do batom
    sale(12, "KIT-BP", 1)                    # kit sem nota: 2 batons + 1 pincel
    sale(13, "BATOM", 1)
    ErpInvoice.create!(company: company, ml_account: account, order_id: 13, status: "emitida") # já baixou no ERP
    sale(14, "BATOM", 1, status: "cancelled")
    sale(15, "BATOM", 1, at: 20.days.ago)    # antiga demais
    sale(16, "BATOM", 1, acc: olist_account) # a conta do Olist: o pedido já reserva no ERP

    patch "/api/stock_sync", params: { account_id: account.id, erp: true }, headers: auth_headers(admin)

    expect(json).to include("erp" => true, "updated" => 3, "erp_listings" => 3)
    expect(ml).to have_received(:update_item).with("MLB1", { available_quantity: 2 }) # 5 − 3
    expect(ml).to have_received(:update_item).with("MLB2", { available_quantity: 1 }) # min(2 ÷ 2, 6 ÷ 1)
    expect(ml).to have_received(:update_item).with("MLB3", { available_quantity: 0 })
    %w[MLB4 MLB5 MLB6 MLB7].each { |id| expect(ml).not_to have_received(:update_item).with(id, anything) }
    expect(account.ml_stock_syncs.find_by(item_id: "MLB1")).to have_attributes(before: 20, after: 2, ok: true)
  end

  it "reativar os pausados por falta de estoque é opção à parte; o pausado à mão fica como está" do
    account.update!(stock_sync_erp: true)
    get "/api/stock_sync", params: { account_id: account.id }, headers: auth_headers(admin)
    expect(json["reactivate_preview"]).to contain_exactly(include("item_id" => "MLB4", "target" => 7, "paused" => true))

    patch "/api/stock_sync", params: { account_id: account.id, reactivate: true }, headers: auth_headers(admin)
    expect(ml).to have_received(:update_item).with("MLB4", { available_quantity: 7 })
    expect(ml).not_to have_received(:update_item).with("MLB5", anything)
    expect(json).to include("reactivate" => true, "reactivate_preview" => nil)
  end

  it "mudança no disponível do ERP atualiza na hora só os anúncios desses SKUs (e dos kits que usam eles)" do
    account.update!(stock_sync_erp: true)
    Stock::MlSync.new(account).apply!(reason: "teste")
    clear_enqueued_jobs
    RSpec::Mocks.space.proxy_for(ml).reset
    allow(ml).to receive(:update_item)

    connection = create(:olist_connection, company: company)
    run = Olist::SyncProducts.start_run(connection, trigger: "auto").first
    base = "https://api.tiny.com.br/public-api/v3"
    products = [ batom, pincel, kit, sem_estoque ].map do |p|
      { "id" => p.olist_id, "sku" => p.sku, "descricao" => p.sku, "tipo" => p.kind, "situacao" => "A", "tipoVariacao" => "N", "precos" => {} }
    end
    stock = [ { "idProduto" => 1, "disponivel" => 5 }, { "idProduto" => 2, "disponivel" => 1 }, { "idProduto" => 4, "disponivel" => -1 } ]
    { "/produtos" => products, "/estoque" => stock }.each do |path, list|
      stub_request(:get, "#{base}#{path}").with(query: hash_including({ "limit" => "100", "offset" => "0" }))
        .to_return(status: 200, body: { itens: list, paginacao: { total: list.size, limit: 100, offset: 0 } }.to_json)
    end
    stub_request(:get, "#{base}/produtos/3/kit").to_return(status: 200, body: [].to_json)
    kit.update!(kit_checked_at: Time.current, olist_updated_at: 1.day.ago)

    Olist::SyncProducts.new(connection, run).call

    expect(Stock::MlSyncJob).to have_been_enqueued.with(company.id, "mudança no estoque do ERP", nil, contain_exactly("PINCEL", "KIT-BP"))
    perform_enqueued_jobs
    expect(ml).to have_received(:update_item).with("MLB2", { available_quantity: 1 }) # min(5 ÷ 2, 1)
    expect(ml).not_to have_received(:update_item).with("MLB1", anything)
  end

  it "empresa sem conta com o estoque do ERP ligado: a leitura do Olist não enfileira nada" do
    connection = create(:olist_connection, company: company)
    run = Olist::SyncProducts.start_run(connection, trigger: "auto").first
    base = "https://api.tiny.com.br/public-api/v3"
    stub_request(:get, "#{base}/produtos").with(query: hash_including({})).to_return(status: 200, body: { itens: [], paginacao: { total: 0 } }.to_json)
    stub_request(:get, "#{base}/estoque").with(query: hash_including({})).to_return(status: 200, body: { itens: [], paginacao: { total: 0 } }.to_json)

    expect { Olist::SyncProducts.new(connection, run).call }.not_to have_enqueued_job(Stock::MlSyncJob)
  end
end
