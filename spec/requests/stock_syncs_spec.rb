require "rails_helper"

# Estoque do Lunna no anúncio do Mercado Livre (17/12/2026). O ML é dublê.
RSpec.describe "/api/stock_sync", type: :request do
  include ActiveJob::TestHelper

  let(:company) { create(:company) }
  let(:admin) { create(:user, :admin, company: company) }
  let(:member) { create(:user, company: company) }
  let(:account) { create(:ml_account, company: company, nickname: "LOJA_B") }
  let(:ml) { instance_double(Ml::Client) }
  let!(:presilha) do
    company.catalog_products.create!(name: "Presilha", sku: "PRES", kind: "simple", source: "lunna", stock_unified: true, stock_unified_source: "lunna")
  end
  let!(:kit20) do
    company.catalog_products.create!(name: "Kit 20", sku: "PRES-K20", kind: "kit", source: "lunna", stock_unified: true, stock_unified_source: "lunna",
                                     kit_components: [ { "sku" => "PRES", "quantity" => 20 } ])
  end

  before do
    allow_any_instance_of(Stock::MlSync).to receive(:client).and_return(ml)
    allow(ml).to receive(:update_item)
    allow(Stock::MlSync).to receive(:writes_blocked?).and_return(false) # o container local tem a trava ligada
    create(:ml_item, ml_account: account, item_id: "MLB1", sku: "PRES-K20", available_quantity: 50, status: "active", logistic_type: "xd_drop_off")
    create(:ml_item, ml_account: account, item_id: "MLB2", sku: "PRES", available_quantity: 3, status: "active", logistic_type: "fulfillment") # Full: nunca
    create(:ml_item, ml_account: account, item_id: "MLB3", sku: "SO-ERP", available_quantity: 9, status: "active", logistic_type: "xd_drop_off") # ERP: nunca
    Stock::Record.call(presilha, { kind: "E", quantity: 1000, unit_cost: 0.15 })
  end


  it "prévia: só anúncios do Lunna fora do Full; kit = saldo do componente ÷ unidades" do
    get "/api/stock_sync", params: { account_id: account.id }, headers: auth_headers(member)

    expect(json).to include("enabled" => false, "listings" => 1)
    expect(json["plan"]).to be_empty # 1000 ÷ 20 = 50, igual ao anúncio

    Stock::Record.call(presilha, { kind: "S", quantity: 40 }) # 960 → 48 kits
    get "/api/stock_sync", params: { account_id: account.id }, headers: auth_headers(member)
    expect(json["plan"]).to contain_exactly(include("item_id" => "MLB1", "sku" => "PRES-K20", "current" => 50, "target" => 48))
  end

  it "ligar grava o saldo; mudança no estoque e a conferência atualizam; tudo fica no histórico; só admin" do
    patch "/api/stock_sync", params: { account_id: account.id, enabled: true }, headers: auth_headers(member)
    expect(response).to have_http_status(:forbidden)

    Stock::Record.call(presilha, { kind: "S", quantity: 70 }) # 930 → 46 kits
    patch "/api/stock_sync", params: { account_id: account.id, enabled: true }, headers: auth_headers(admin)
    expect(json).to include("enabled" => true, "updated" => 1)
    expect(ml).to have_received(:update_item).with("MLB1", { available_quantity: 46 })
    expect(account.ml_stock_syncs.last).to have_attributes(item_id: "MLB1", before: 50, after: 46, ok: true)

    Stock::Record.call(presilha, { kind: "S", quantity: 930 }) # zera → 0
    perform_enqueued_jobs
    expect(ml).to have_received(:update_item).with("MLB1", { available_quantity: 0 })
    expect(ml).not_to have_received(:update_item).with("MLB2", anything)
    expect(ml).not_to have_received(:update_item).with("MLB3", anything)

    get "/api/stock_sync", params: { account_id: account.id }, headers: auth_headers(member)
    expect(json["plan"]).to be_empty
    expect(json["log"].first).to include("item_id" => "MLB1", "before" => 46, "after" => 0, "ok" => true)
  end

  it "conta desligada não grava; no ambiente sem escrita só registra o que faria" do
    Stock::MlSyncJob.perform_now(company.id)
    expect(ml).not_to have_received(:update_item)

    Stock::Record.call(presilha, { kind: "S", quantity: 100 })
    allow(Stock::MlSync).to receive(:writes_blocked?).and_return(true)
    account.update!(stock_sync_enabled: true)
    Stock::MlSyncJob.perform_now(company.id)
    expect(ml).not_to have_received(:update_item)
    expect(Stock::MlSync.new(account).apply!(reason: "teste")).to eq(0) # simulado não conta como gravado
    expect(account.ml_stock_syncs.last).to have_attributes(ok: false, after: 45)
    expect(account.ml_stock_syncs.last.error).to include("simulado")
  end

  it "na hora, só os anúncios do SKU que mudou e dos kits que usam ele (18/12/2026)" do
    outro = company.catalog_products.create!(name: "Outro", sku: "OUTRO", kind: "simple", source: "lunna", stock_unified: true, stock_unified_source: "lunna")
    create(:ml_item, ml_account: account, item_id: "MLB9", sku: "OUTRO", available_quantity: 99, status: "active", logistic_type: "xd_drop_off")
    Stock::Record.call(outro, { kind: "E", quantity: 5, unit_cost: 1 })
    account.update!(stock_sync_enabled: true)
    clear_enqueued_jobs

    expect(Stock::MlSync.affected_skus(presilha)).to contain_exactly("PRES", "PRES-K20")
    Stock::Record.call(presilha, { kind: "S", quantity: 100 }) # 900 → 45 kits
    expect(Stock::MlSyncJob).to have_been_enqueued.with(company.id, "mudança no estoque", presilha.id)
    perform_enqueued_jobs

    expect(ml).to have_received(:update_item).with("MLB1", { available_quantity: 45 })
    expect(ml).not_to have_received(:update_item).with("MLB9", anything) # OUTRO também está diferente (99 × 5), mas não mudou agora

    Stock::MlSyncJob.perform_now # conferência: corrige todos
    expect(ml).to have_received(:update_item).with("MLB9", { available_quantity: 5 })
  end
end
