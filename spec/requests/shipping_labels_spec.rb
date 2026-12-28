require "rails_helper"

# "Gerar etiquetas" da aba Faturado/Declarado (28/12/2026). O GET /shipment_labels muda o envio no ML (printed): só
# existe aqui com WebMock, nunca numa venda real.
RSpec.describe "Vendas: gerar etiquetas", type: :request do
  let(:company) { create(:company) }
  let(:editor) { create(:user, :editor, company: company) }
  let(:account) { create(:ml_account, company: company, nickname: "MANUORTIZ") }

  def sale(id, shipping_id:, substatus:, status: "ready_to_ship", logistic: "xd_drop_off", pack: nil)
    MlOrder.create!(order_id: id, ml_account: account, status: "paid", date_created: 1.day.ago, shipping_id: shipping_id, pack_id: pack,
      shipment: { "status" => status, "substatus" => substatus, "logistic_type" => logistic }, shipment_synced_at: Time.current)
  end

  def live(shipping_id, substatus, status: "ready_to_ship", logistic: "xd_drop_off")
    stub_request(:get, "https://api.mercadolibre.com/shipments/#{shipping_id}")
      .to_return(status: 200, body: { id: shipping_id, status: status, substatus: substatus, logistic_type: logistic }.to_json)
  end

  let(:labels_url) { %r{https://api.mercadolibre.com/shipment_labels} }

  before { allow(Ml::OAuth).to receive(:refresh!) }

  it "confere no ML (envio relido agora) e diz o que sai: uma etiqueta por envio, reimpressão marcada" do
    sale(1, shipping_id: 900, substatus: "ready_to_print", pack: 77)
    sale(2, shipping_id: 900, substatus: "ready_to_print", pack: 77)
    sale(3, shipping_id: 901, substatus: "ready_to_print")
    live(900, "ready_to_print")
    live(901, "printed")

    post "/api/sales/shipping_labels/preview", params: { account_id: account.id, order_ids: [ 1, 2, 3 ] }, headers: auth_headers(editor)

    expect(json).to include("ok" => true, "blocked" => [], "format" => "pdf")
    expect(json["carts"]).to contain_exactly(
      include("shipping_id" => 900, "order_ids" => [ 1, 2 ], "reprint" => false),
      include("shipping_id" => 901, "order_ids" => [ 3 ], "reprint" => true)
    )
    expect(MlOrder.find(3).shipment["substatus"]).to eq("printed") # leitura guardada atualizada
    expect(WebMock).not_to have_requested(:get, labels_url)
  end

  it "gera um arquivo só com as etiquetas, guarda o formato na conta e relê os envios" do
    sale(1, shipping_id: 900, substatus: "ready_to_print")
    sale(3, shipping_id: 901, substatus: "ready_to_print")
    live(900, "ready_to_print")
    live(901, "ready_to_print")
    labels = stub_request(:get, labels_url).with(query: { shipment_ids: "900,901", response_type: "zpl2" })
      .to_return(status: 200, body: "PK-zip", headers: { "Content-Type" => "application/zip" })

    post "/api/sales/shipping_labels", params: { account_id: account.id, order_ids: [ 1, 3 ], label_format: "zpl" }, headers: auth_headers(editor)

    expect(labels).to have_been_requested.once
    expect(response).to have_http_status(:ok)
    expect(response.body).to eq("PK-zip")
    expect(response.headers["Content-Disposition"]).to match(/etiquetas-manuortiz-.*\.zip/)
    expect(account.reload.label_format).to eq("zpl")
    expect(MlOrder.where(order_id: [ 1, 3 ]).pluck(:shipment_synced_at)).to all(be_nil)
  end

  it "alguma venda sem etiqueta a gerar recusa tudo, com o motivo de cada uma, sem pedir etiqueta ao ML" do
    sale(1, shipping_id: 900, substatus: "ready_to_print")
    sale(2, shipping_id: 902, substatus: "invoice_pending")
    sale(3, shipping_id: 903, substatus: "in_warehouse", logistic: "fulfillment")
    sale(4, shipping_id: 904, substatus: "ready_to_print")
    live(900, "ready_to_print")
    live(902, "invoice_pending")
    live(903, "in_warehouse", logistic: "fulfillment")
    live(904, nil, status: "shipped") # já postada desde a última leitura

    post "/api/sales/shipping_labels", params: { account_id: account.id, order_ids: [ 1, 2, 3, 4 ] }, headers: auth_headers(editor)

    expect(response).to have_http_status(:unprocessable_entity)
    expect(json["blocked"]).to contain_exactly(
      { "order_id" => 2, "reason" => "falta emitir a NF-e ou a DC-e (Aprovado), ou o ML ainda está liberando a etiqueta" },
      { "order_id" => 3, "reason" => "Full: quem prepara e etiqueta é o Mercado Livre" },
      { "order_id" => 4, "reason" => "já enviada" }
    )
    expect(WebMock).not_to have_requested(:get, labels_url)
  end

  it "erro do ML vira mensagem; quem só vê a seção não gera" do
    sale(1, shipping_id: 900, substatus: "ready_to_print")
    live(900, "ready_to_print")
    stub_request(:get, labels_url).to_return(status: 400, body: { message: "shipment not printable" }.to_json)

    post "/api/sales/shipping_labels", params: { account_id: account.id, order_ids: [ 1 ] }, headers: auth_headers(editor)
    expect(response).to have_http_status(:bad_gateway)
    expect(json["errors"].first).to include("O Mercado Livre não gerou as etiquetas (400)")

    viewer = create(:user, company: company)
    post "/api/sales/shipping_labels", params: { account_id: account.id, order_ids: [ 1 ] }, headers: auth_headers(viewer)
    expect(response).to have_http_status(:forbidden)
  end
end
