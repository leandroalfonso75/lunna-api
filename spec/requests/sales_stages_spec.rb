require "rails_helper"

# Abas por situação da seção Vendas (28/12/2026): Todos, Em aberto, Aprovado, Faturado/Preparando envio, Enviado e
# Canceladas, pela situação de agora do envio no ML; e o botão "Emitir DC-e" da conta CPF.
RSpec.describe "Vendas: abas por situação e DC-e", type: :request do
  let(:company) { create(:company) }
  let(:editor) { create(:user, :editor, company: company) }
  let(:account) { create(:ml_account, company: company, doc_type: "CPF") }

  def sale(id, status: "paid", shipment: nil, pack: nil, shipping_id: :auto, account: self.account, tags: [])
    MlOrder.create!(order_id: id, ml_account: account, status: status, date_created: 1.day.ago, total_amount: 50,
      shipping_id: shipping_id == :auto ? (shipment ? id + 1000 : nil) : shipping_id, pack_id: pack, shipment: shipment,
      shipment_synced_at: shipment ? Time.current : nil, payload: { "tags" => tags })
  end

  def ship(status, substatus = nil, logistic = "xd_drop_off", **extra)
    { "status" => status, "substatus" => substatus, "logistic_type" => logistic }.merge(extra.stringify_keys)
  end

  def stages
    get "/api/sales", params: { account_id: account.id }, headers: auth_headers(editor)
    json["sales"].to_h { |s| [ s["order_id"], s["stage"]["key"] ] }
  end

  before do
    sale(1, shipment: ship("pending", "buffered", release_date: "2026-12-30T00:00:00.000Z"))
    sale(2, shipment: ship("ready_to_ship", "invoice_pending", post_deadline: 1.hour.from_now.iso8601))
    sale(3, shipment: ship("ready_to_ship", "invoice_pending", post_deadline: 2.hours.ago.iso8601))
    sale(4, shipment: ship("ready_to_ship", "ready_to_print"))
    sale(5, shipment: ship("ready_to_ship", "in_warehouse", "fulfillment"))
    sale(6, shipment: ship("shipped"))
    sale(7, shipment: ship("delivered", nil, "fulfillment"))
    sale(8, status: "cancelled", shipment: ship("cancelled"))
    sale(9, shipment: ship("cancelled"))
    sale(10) # sem envio do ML, paga
    sale(11, tags: [ "delivered" ]) # sem envio do ML, entregue
    sale(12, status: "payment_required")
    sale(13, shipment: ship("ready_to_ship", "printed"))
    sale(14, shipment: ship("not_delivered")) # não entregue: fica em Enviado, com aviso
  end

  it "classifica cada venda na aba da situação de agora (Full fica em Preparando envio até o ML despachar)" do
    expect(stages).to eq(1 => "open", 2 => "approved", 3 => "approved", 4 => "invoiced", 5 => "preparing",
      6 => "shipped", 7 => "delivered", 8 => "cancelled", 9 => "cancelled", 10 => "open", 11 => "delivered", 12 => nil,
      13 => "preparing", 14 => "shipped")
    expect(json["counts"]["stage"]).to eq("all" => 14, "open" => 2, "approved" => 2, "invoiced" => 1, "preparing" => 2,
                                          "shipped" => 2, "delivered" => 2, "cancelled" => 2)
    rows = json["sales"].index_by { |r| r["order_id"] }
    expect(rows[4]["stage"]).to include("label" => "Faturado/Declarado", "label_state" => "ready")
    expect(rows[13]["stage"]).to include("label" => "Preparando envio", "label_state" => "reprint")
    expect(rows[5]["stage"]["label_state"]).to be_nil # Full
  end

  it "filtra pela aba e marca a venda liberada que passou do prazo de postagem como atrasada, com o documento da conta" do
    get "/api/sales", params: { account_id: account.id, stage: "approved" }, headers: auth_headers(editor)

    rows = json["sales"].index_by { |s| s["order_id"] }
    expect(rows.keys).to contain_exactly(2, 3)
    expect(rows[3]["stage"]).to include("label" => "Aprovado", "late" => true, "document" => "dce", "dce_ready" => true)
    expect(rows[2]["stage"]).to include("late" => false)
    expect(json["total"]).to eq(2)
  end

  it "o aviso de envios a completar conta só os nunca lidos (os relidos a cada rodada não contam)" do
    MlOrder.update_all(shipment_synced_at: 1.hour.ago)
    sale(50, shipping_id: 5050)
    get "/api/sales", params: { account_id: account.id }, headers: auth_headers(editor)
    expect(json["sync"]["pending_shipments"]).to eq(1)
  end

  it "DC-e confirmada e o ML ainda gerando o CT-e: já em Faturado/Declarado, aguardando o ML liberar a etiqueta" do
    MlDceEmission.create!(company: company, ml_account: account, order_id: 2, shipping_id: 1002, order_ids: [ 2 ], status: "emitida")
    get "/api/sales", params: { account_id: account.id, stage: "invoiced" }, headers: auth_headers(editor)

    row = json["sales"].find { |r| r["order_id"] == 2 }
    expect(row["stage"]).to include("key" => "invoiced", "waiting_ml" => true, "label_state" => nil, "dce_ready" => false)
    expect(json["sales"].find { |r| r["order_id"] == 4 }["stage"]).to include("waiting_ml" => false, "label_state" => "ready")
  end

  it "só a nota no ERP emitida: vai para Faturado/Declarado, falta a DC-e (ainda emitível ali) e a etiqueta espera" do
    ErpInvoice.create!(company: company, ml_account: account, order_id: 2, order_ids: [ 2 ], status: "emitida", number: 3512)
    get "/api/sales", params: { account_id: account.id, stage: "invoiced" }, headers: auth_headers(editor)

    stage = json["sales"].find { |r| r["order_id"] == 2 }["stage"]
    expect(stage).to include("key" => "invoiced", "waiting_ml" => true, "waiting_reason" => "Falta a DC-e para o ML liberar a etiqueta",
                             "dce_ready" => true, "label_state" => nil, "docs" => { "dce" => "pendente", "nfe" => "emitida" })

    post "/api/sales/content_declarations", params: { account_id: account.id, order_ids: [ 2 ] }, headers: auth_headers(editor)
    expect(json["ok"]).to be(true) # a DC-e que falta pode sair em Faturado/Declarado
  end

  it "PJ não contribuinte (escolhido em Configurações > Contas) usa DC-e; PJ contribuinte não vê DC-e" do
    account.update!(doc_type: "CNPJ", fiscal_profile: "pj_nao_contribuinte")
    get "/api/sales", params: { account_id: account.id, stage: "approved" }, headers: auth_headers(editor)
    expect(json["sales"].map { |s| s["stage"]["document"] }.uniq).to eq([ "dce" ])

    account.update!(fiscal_profile: nil) # automático: CNPJ = contribuinte
    get "/api/sales", params: { account_id: account.id, stage: "approved" }, headers: auth_headers(editor)
    expect(json["sales"].map { |s| s["stage"].slice("document", "dce_ready", "dce_block", "dce_deadline") }.uniq)
      .to eq([ { "document" => "nfe", "dce_ready" => false, "dce_block" => nil, "dce_deadline" => nil } ])
    expect(json["sales"].first["stage"]["docs"]).to eq({ "dce" => nil, "nfe" => "pendente" })
  end

  it "conta CNPJ: a venda aprovada pede NF-e e não libera DC-e" do
    account.update!(doc_type: "CNPJ")
    get "/api/sales", params: { account_id: account.id, stage: "approved" }, headers: auth_headers(editor)
    expect(json["sales"].map { |s| s["stage"].slice("document", "dce_ready") }.uniq).to eq([ { "document" => "nfe", "dce_ready" => false } ])
  end

  describe "Emitir DC-e (POST /api/sales/content_declarations)" do
    include ActiveJob::TestHelper

    it "vendas aptas: uma emissão por envio (carrinho), em segundo plano; nada é enviado ao ML na hora" do
      sale(20, shipment: ship("ready_to_ship", "invoice_pending"), pack: 555, shipping_id: 9000)
      sale(21, shipment: ship("ready_to_ship", "invoice_pending"), pack: 555, shipping_id: 9000)

      expect {
        post "/api/sales/content_declarations", params: { account_id: account.id, order_ids: [ 2, 20 ] }, headers: auth_headers(editor)
      }.to have_enqueued_job(Ml::DceEmissionJob).exactly(2).times

      expect(response).to have_http_status(:ok)
      expect(json["ok"]).to be(true)
      expect(json["carts"].map { |c| c["order_ids"] }).to contain_exactly([ 2 ], [ 20, 21 ])
      expect(json["carts"].map { |c| c["emission"]["status"] }.uniq).to eq([ "processando" ])
      expect(MlDceEmission.find_by(shipping_id: 9000)).to have_attributes(order_id: 20, pack_id: 555, order_ids: [ 20, 21 ])
      expect(WebMock).not_to have_requested(:any, /mercadolibre/)
    end

    it "alguma venda não apta bloqueia tudo, dizendo o motivo de cada uma; nada é agendado" do
      sale(22, shipment: ship("ready_to_ship", "invoice_pending", "self_service"))

      expect {
        post "/api/sales/content_declarations", params: { account_id: account.id, order_ids: [ 2, 1, 4, 22 ] }, headers: auth_headers(editor)
      }.not_to have_enqueued_job(Ml::DceEmissionJob)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(json["blocked"]).to contain_exactly(
        { "order_id" => 1, "reason" => "ainda não é o dia de postar (Em aberto)" },
        { "order_id" => 4, "reason" => "DC-e já emitida" },
        { "order_id" => 22, "reason" => "esta logística não usa DC-e" }
      )
      expect(MlDceEmission.count).to eq(0)
    end

    it "não emite de novo o envio que já tem DC-e emitida ou em emissão pelo Lunna" do
      MlDceEmission.create!(company: company, ml_account: account, order_id: 2, shipping_id: 1002, order_ids: [ 2 ])

      post "/api/sales/content_declarations", params: { account_id: account.id, order_ids: [ 2 ] }, headers: auth_headers(editor)

      expect(json["blocked"]).to eq([ { "order_id" => 2, "reason" => "DC-e já emitida ou em emissão pelo Lunna" } ])
      get "/api/sales", params: { account_id: account.id, stage: "approved" }, headers: auth_headers(editor)
      row = json["sales"].find { |r| r["order_id"] == 2 }
      expect(row["stage"]).to include("dce_ready" => false, "dce_block" => "DC-e já emitida ou em emissão pelo Lunna")
      expect(row["stage"]["dce"]).to include("status" => "processando")
    end

    it "conta CNPJ não emite DC-e; quem só vê a seção não pode" do
      account.update!(doc_type: "CNPJ")
      post "/api/sales/content_declarations", params: { account_id: account.id, order_ids: [ 2 ] }, headers: auth_headers(editor)
      expect(json["blocked"]).to eq([ { "order_id" => 2, "reason" => "conta sem DC-e (PJ contribuinte: a venda segue com NF-e)" } ])

      viewer = create(:user, company: company)
      post "/api/sales/content_declarations", params: { account_id: account.id, order_ids: [ 2 ] }, headers: auth_headers(viewer)
      expect(response).to have_http_status(:forbidden)
    end

    it "mostra o prazo de 3 dias da DC-e (da liberação do envio) nas abas Em aberto e Aprovado e baixa o PDF pelo ML" do
      MlOrder.find(2).update_columns(shipment: ship("ready_to_ship", "invoice_pending", status_history: { "date_ready_to_ship" => "2026-12-28T02:15:51.000-04:00" }))
      get "/api/sales", params: { account_id: account.id }, headers: auth_headers(editor)
      rows = json["sales"].index_by { |r| r["order_id"] }
      expect(Time.zone.parse(rows[2]["stage"]["dce_deadline"])).to eq(Time.zone.parse("2026-12-31T02:15:51.000-04:00"))
      expect(Time.zone.parse(rows[1]["stage"]["dce_deadline"])).to eq(Time.zone.parse("2027-01-02T00:00:00Z")) # libera em 30/12
      expect(rows[3]["stage"]["dce_deadline"]).to be_present # sem data de liberação: da venda
      expect(rows[6]["stage"]["dce_deadline"]).to be_nil

      emission = MlDceEmission.create!(company: company, ml_account: account, order_id: 4, shipping_id: 1004, order_ids: [ 4 ], status: "emitida",
        documents: [ { "dce_key" => "6989", "document_type" => "DCE", "status" => "authorized",
                       "files" => [ { "format" => "pdf", "location" => "/mlb/order/4/dce/info/6989?doctype=pdf" } ] } ])
      allow(Ml::OAuth).to receive(:refresh!)
      stub_request(:get, "https://api.mercadolibre.com/mlb/order/4/dce/info/6989?doctype=pdf").to_return(status: 200, body: "%PDF-1.4", headers: { "Content-Type" => "application/pdf" })

      get "/api/sales/content_declarations/#{emission.id}/file", params: { account_id: account.id, key: "6989", doctype: "pdf" }, headers: auth_headers(editor)

      expect(response).to have_http_status(:ok)
      expect(response.body).to eq("%PDF-1.4")
      expect(response.headers["Content-Disposition"]).to include("dce-4.pdf")

      get "/api/sales/content_declarations/#{emission.id}/file", params: { account_id: account.id, key: "outra", doctype: "pdf" }, headers: auth_headers(editor)
      expect(response).to have_http_status(:not_found)
    end
  end
end
