require "rails_helper"

# Nota fiscal no ERP a partir das vendas (17/12/2026). Mercado Livre e Olist são dublês: nada sai daqui.
RSpec.describe "/api/sales/erp_invoices", type: :request do
  let(:company) { create(:company) }
  let(:admin) { create(:user, :admin, company: company) }
  let(:member) { create(:user, company: company) }
  let(:account) { create(:ml_account, company: company, nickname: "LOJA_B") }
  let(:ml) { instance_double(Ml::Client) }
  let(:olist) { instance_double(Olist::Client) }
  let(:billing) do
    { "billing_info" => { "doc_type" => "CPF", "doc_number" => "12345678909", "additional_info" => [
      { "type" => "FIRST_NAME", "value" => "Ana" }, { "type" => "LAST_NAME", "value" => "Souza" },
      { "type" => "STREET_NAME", "value" => "Rua A" }, { "type" => "STREET_NUMBER", "value" => "10" },
      { "type" => "NEIGHBORHOOD", "value" => "Centro" }, { "type" => "CITY_NAME", "value" => "Campinas" },
      { "type" => "STATE_CODE", "value" => "BR-SP" }, { "type" => "ZIP_CODE", "value" => "13010-000" } ] } }
  end

  before do
    create(:olist_connection, company: company)
    create(:olist_product, company: company, sku: "SKU-1", cost_price: 15, status: "A", kind: "S", olist_id: 777)
    MlOrder.create!(order_id: 9001, ml_account: account, status: "paid", date_created: 1.day.ago, total_amount: 60)
    MlOrderItem.create!(order_id: 9001, item_id: "MLB1", sku: "SKU-1", title: "Stick BR01", quantity: 2, unit_price: 30)
    MlOrder.create!(order_id: 9002, ml_account: account, status: "paid", date_created: 1.day.ago, total_amount: 40)
    MlOrderItem.create!(order_id: 9002, item_id: "MLB2", sku: "SEM-ERP", title: "Outro", quantity: 1, unit_price: 40)
    allow_any_instance_of(Olist::SaleInvoice).to receive(:ml_client).and_return(ml)
    allow_any_instance_of(Olist::SaleInvoice).to receive(:olist_client).and_return(olist)
    allow(ml).to receive(:billing_info).and_return(billing)
    allow(olist).to receive(:orders).and_return({ "itens" => [ { "id" => 1 } ] })
    allow(olist).to receive(:order).and_return({ "naturezaOperacao" => { "id" => 55, "nome" => "Venda de mercadoria" } })
    Rails.cache.clear
  end

  it "conferência: destinatário, valores no modo escolhido, o que falta e a natureza padrão" do
    post "/api/sales/erp_invoices/preview", params: { account_id: account.id, order_ids: [ 9001, 9002 ], mode: "custo" }, headers: auth_headers(admin)

    expect(json["nature_id"]).to eq(55)
    ok, bad = json["sales"]
    expect(ok["buyer"]).to include("name" => "Ana Souza", "doc" => "12345678909")
    expect(ok["buyer"]["address"]).to include("city" => "Campinas", "uf" => "SP", "cep" => "13010000")
    expect(ok["items"].first).to include("unit" => 15.0, "sale_unit" => 30.0, "quantity" => 2)
    expect(ok).to include("total" => 30.0, "ready" => true)
    expect(bad["problems"]).to include("SEM-ERP: SKU não encontrado no ERP")

    # "Todas as contas": cada venda pela sua conta
    post "/api/sales/erp_invoices/preview", params: { account_id: "all", order_ids: [ 9001 ] }, headers: auth_headers(admin)
    expect(json["sales"].map { |x| x["order_id"] }).to eq([ 9001 ])
  end

  it "emite: contato, pedido com a observação, nota autorizada; não emite duas vezes; só quem altera Vendas" do
    post "/api/sales/erp_invoices", params: { account_id: account.id, order_ids: [ 9001 ] }, headers: auth_headers(member.tap { |u| u.update!(permissions: Permissions.default) })
    expect(response).to have_http_status(:forbidden)

    allow(olist).to receive(:contacts).and_return({ "itens" => [] })
    allow(olist).to receive(:create_contact).and_return({ "id" => 31 })
    allow(olist).to receive(:create_order).and_return({ "id" => 41, "numeroPedido" => "1500" })
    allow(olist).to receive(:generate_invoice).and_return({ "id" => 51, "numero" => 321, "serie" => 1 })
    allow(olist).to receive(:authorize_invoice).and_return({ "situacao" => 6, "chaveAcesso" => "3526", "linkAcesso" => "https://x" })
    allow(olist).to receive(:invoice_link).and_return({ "link" => "https://danfe" })
    allow(olist).to receive(:add_order_markers)
    allow(olist).to receive(:update_order_status)

    post "/api/sales/erp_invoices",
      params: { account_id: account.id, order_ids: [ 9001, 9002 ], mode: "outro", values: { "9001" => { "MLB1" => "12,50" } } }, headers: auth_headers(admin)

    first, second = json["results"]
    expect(first).to include("ok" => true)
    expect(first["invoice"]).to include("number" => 321, "status" => "emitida", "sefaz_status" => "Autorizada", "link" => "https://danfe")
    expect(second).to include("ok" => false)
    expect(second["message"]).to include("SKU não encontrado no ERP")
    expect(olist).to have_received(:create_order).with(hash_including(
      idContato: 31, numeroOrdemCompra: "9001", naturezaOperacao: { id: 55 }, observacoes: "Saída de estoque — venda LOJA_B #9001",
      itens: [ hash_including(produto: { id: 777 }, quantidade: 2, valorUnitario: 12.5) ]))

    expect(olist).to have_received(:add_order_markers).with(41, [ "Saída LOJA_B" ])
    expect(olist).to have_received(:update_order_status).with(41, 5)

    post "/api/sales/erp_invoices", params: { account_id: account.id, order_ids: [ 9001 ] }, headers: auth_headers(admin)
    expect(json["results"].first["message"]).to include("já tem nota emitida")
    expect(olist).to have_received(:create_order).once

    get "/api/sales", params: { account_id: account.id }, headers: auth_headers(admin)
    row = json["sales"].find { |s| s["order_id"] == 9001 }
    expect(row["erp_invoice"]).to include("number" => 321, "status" => "emitida")
  end

  describe "cliente que já existe no Olist (23/12/2026)" do
    before do
      allow(olist).to receive(:create_order).and_return({ "id" => 41, "numeroPedido" => "1500" })
      allow(olist).to receive(:generate_invoice).and_return({ "id" => 51, "numero" => 321, "serie" => 1 })
      allow(olist).to receive(:authorize_invoice).and_return({ "situacao" => 6, "chaveAcesso" => "3526" })
      allow(olist).to receive(:invoice_link).and_return({ "link" => "https://danfe" })
      allow(olist).to receive(:add_order_markers)
      allow(olist).to receive(:update_order_status)
    end

    it "acha o contato pelo CPF com pontuação, sem criar outro nem mexer no cadastro" do
      allow(olist).to receive(:contacts) { |p| p[:cpfCnpj] == "123.456.789-09" ? { "itens" => [ { "id" => 77, "situacao" => "A" } ] } : { "itens" => [] } }
      allow(olist).to receive(:create_contact)
      post "/api/sales/erp_invoices", params: { account_id: account.id, order_ids: [ 9001 ] }, headers: auth_headers(admin)
      expect(json["results"].first).to include("ok" => true)
      expect(olist).not_to have_received(:create_contact)
      expect(olist).to have_received(:create_order).with(hash_including(idContato: 77))
    end

    it "409 \"já existe\" ao criar: reaproveita o idContatoExistente e emite" do
      allow(olist).to receive(:contacts).and_return({ "itens" => [] })
      body = { mensagem: "Contato com CPF já existe", detalhes: [ { campo: "cpfCnpj", mensagem: "já existe" }, { campo: "idContatoExistente", mensagem: "898160957" } ] }.to_json
      allow(olist).to receive(:create_contact).and_raise(Olist::Client::Error.new(status: 409, path: "/contatos", body: body))
      allow(olist).to receive(:contact).with(898160957).and_return({ "id" => 898160957, "situacao" => "A" })
      post "/api/sales/erp_invoices", params: { account_id: account.id, order_ids: [ 9001 ] }, headers: auth_headers(admin)
      expect(json["results"].first).to include("ok" => true)
      expect(olist).to have_received(:create_order).with(hash_including(idContato: 898160957))
    end

    it "contato existente inativo: não emite e explica o que fazer, também para CNPJ" do
      billing["billing_info"]["doc_number"] = "11222333000181"
      allow(olist).to receive(:contacts) { |p| p[:cpfCnpj] == "11.222.333/0001-81" ? { "itens" => [ { "id" => 88, "situacao" => "I" } ] } : { "itens" => [] } }
      post "/api/sales/erp_invoices", params: { account_id: account.id, order_ids: [ 9001 ] }, headers: auth_headers(admin)
      res = json["results"].first
      expect(res).to include("ok" => false)
      expect(res["message"]).to eq("O cliente deste CNPJ já está cadastrado no Olist como inativo (contato nº 88). Reative o contato no Olist e emita a nota de novo.")
      expect(olist).not_to have_received(:create_order)
    end

    it "409 sem o id do contato existente continua como erro do ERP" do
      allow(olist).to receive(:contacts).and_return({ "itens" => [] })
      allow(olist).to receive(:create_contact).and_raise(Olist::Client::Error.new(status: 409, path: "/contatos", body: "{}"))
      post "/api/sales/erp_invoices", params: { account_id: account.id, order_ids: [ 9001 ] }, headers: auth_headers(admin)
      expect(json["results"].first["message"]).to include("O ERP recusou")
      expect(olist).not_to have_received(:create_order)
    end
  end

  it "erro do ERP fica na venda; a nova tentativa continua sem criar outro pedido" do
    allow(olist).to receive(:contacts).and_return({ "itens" => [ { "id" => 31 } ] })
    allow(olist).to receive(:create_order).and_return({ "id" => 41, "numeroPedido" => "1500" })
    calls = 0
    allow(olist).to receive(:generate_invoice) do
      calls += 1
      raise Olist::Client::Error.new(status: 400, path: "/pedidos/41/gerar-nota-fiscal", body: "produto sem NCM") if calls == 1

      { "id" => 51, "numero" => 322, "serie" => 1 }
    end
    allow(olist).to receive(:authorize_invoice).and_return({ "situacao" => 6, "chaveAcesso" => "3526" })
    allow(olist).to receive(:invoice_link).and_return({ "link" => "https://danfe" })
    allow(olist).to receive(:add_order_markers)
    allow(olist).to receive(:update_order_status).and_raise(Olist::Client::Error.new(status: 400, path: "/x", body: "situação inválida"))

    post "/api/sales/erp_invoices", params: { account_id: account.id, order_ids: [ 9001 ] }, headers: auth_headers(admin)
    expect(json["results"].first).to include("ok" => false)
    expect(json["results"].first["message"]).to include("produto sem NCM")

    post "/api/sales/erp_invoices", params: { account_id: account.id, order_ids: [ 9001 ] }, headers: auth_headers(admin)
    expect(json["results"].first).to include("ok" => true)
    expect(json["results"].first["message"]).to include("Aviso: não consegui passar o pedido 1500 para \"Enviado\"")
    expect(olist).to have_received(:create_order).once
    expect(ErpInvoice.where(order_id: 9001).count).to eq(1)
  end
  describe "carrinho: uma nota com todos os produtos (28/12/2026)" do
    before do
      create(:olist_product, company: company, sku: "SKU-2", cost_price: 9, status: "A", kind: "S", olist_id: 778)
      MlOrder.where(order_id: 9001).update_all(pack_id: 555, shipping_id: 700)
      MlOrder.create!(order_id: 9003, ml_account: account, status: "paid", date_created: 1.day.ago, total_amount: 25, pack_id: 555, shipping_id: 700)
      MlOrderItem.create!(order_id: 9003, item_id: "MLB1", sku: "SKU-2", title: "Stick BR02", quantity: 1, unit_price: 25)
      MlOrder.create!(order_id: 9004, ml_account: account, status: "cancelled", date_created: 1.day.ago, total_amount: 5, pack_id: 555)
      allow(olist).to receive(:contacts).and_return({ "itens" => [ { "id" => 31, "situacao" => "A" } ] })
      allow(olist).to receive(:create_order).and_return({ "id" => 41, "numeroPedido" => "1500" })
      allow(olist).to receive(:generate_invoice).and_return({ "id" => 51, "numero" => 321, "serie" => 1 })
      allow(olist).to receive(:authorize_invoice).and_return({ "situacao" => 6, "chaveAcesso" => "3526" })
      allow(olist).to receive(:invoice_link).and_return({ "link" => "https://danfe" })
      allow(olist).to receive(:add_order_markers)
      allow(olist).to receive(:update_order_status)
    end

    it "marcar uma venda do carrinho já leva a outra: a conferência mostra uma nota com os dois produtos e o valor somado" do
      post "/api/sales/erp_invoices/preview", params: { account_id: account.id, order_ids: [ 9003 ] }, headers: auth_headers(admin)

      expect(json["sales"].size).to eq(1)
      cart = json["sales"].first
      expect(cart).to include("order_id" => 9001, "order_ids" => [ 9001, 9003 ], "pack_id" => 555, "total" => 85.0, "ready" => true)
      expect(cart["items"].map { |i| [ i["key"], i["sku"], i["quantity"] ] }).to eq([ [ "9001:MLB1", "SKU-1", 2 ], [ "9003:MLB1", "SKU-2", 1 ] ])
    end

    it "emite um pedido e uma nota para o carrinho inteiro; a nota aparece nas duas vendas e não sai outra" do
      post "/api/sales/erp_invoices",
        params: { account_id: account.id, order_ids: [ 9001, 9003 ], mode: "outro", values: { "9001" => { "9001:MLB1" => "10", "9003:MLB1" => "7,5" } } },
        headers: auth_headers(admin)

      expect(json["results"].size).to eq(1)
      expect(json["results"].first).to include("ok" => true, "order_ids" => [ 9001, 9003 ])
      expect(json["results"].first["message"]).to include("Carrinho: 2 vendas na mesma nota")
      expect(olist).to have_received(:create_order).once.with(hash_including(
        numeroOrdemCompra: "555", observacoes: "Saída de estoque — venda LOJA_B carrinho 555 (vendas 9001, 9003)",
        itens: [ hash_including(produto: { id: 777 }, quantidade: 2, valorUnitario: 10.0), hash_including(produto: { id: 778 }, quantidade: 1, valorUnitario: 7.5) ]))
      expect(ErpInvoice.last).to have_attributes(order_id: 9001, order_ids: [ 9001, 9003 ], amount: 27.5)

      get "/api/sales", params: { account_id: account.id }, headers: auth_headers(admin)
      notes = json["sales"].to_h { |r| [ r["order_id"], r.dig("erp_invoice", "number") ] }
      expect(notes).to include(9001 => 321, 9003 => 321)

      post "/api/sales/erp_invoices", params: { account_id: account.id, order_ids: [ 9003 ] }, headers: auth_headers(admin)
      expect(json["results"].first).to include("ok" => false)
      expect(json["results"].first["message"]).to include("já tem nota emitida no ERP (nº 321)")
      expect(olist).to have_received(:create_order).once
    end

    it "nota antiga feita só para uma venda do carrinho bloqueia o carrinho e avisa qual venda tem a nota" do
      ErpInvoice.create!(company: company, ml_account: account, order_id: 9003, order_ids: [ 9003 ], status: "emitida", number: 3411)

      post "/api/sales/erp_invoices/preview", params: { account_id: account.id, order_ids: [ 9001 ] }, headers: auth_headers(admin)

      expect(json["sales"].first["problems"]).to include("nota já emitida no ERP (nº 3411) na venda 9003 do carrinho")
      expect(json["sales"].first["ready"]).to be(false)
    end
  end
end
