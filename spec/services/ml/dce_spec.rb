require "rails_helper"

# Emissão da DC-e pelo Lunna (28/12/2026). O POST de emissão só existe aqui com WebMock: nunca numa venda real.
RSpec.describe Ml::Dce do
  let(:account) { create(:ml_account, doc_type: "CPF") }
  let(:emission) do
    MlDceEmission.create!(company_id: account.company_id, ml_account: account, order_id: 2000020414357586, shipping_id: 48923955877,
                          pack_id: 2000016837074529, order_ids: [ 2000020414357586 ])
  end
  let(:info_url) { "https://api.mercadolibre.com/mlb/order/2000020414357586/dce/info" }
  let(:emit_url) { "https://api.mercadolibre.com/mlb/order/2000020414357586/dce/emission" }
  # formato real lido em 28/12/2026 (GET /mlb/order/{id}/dce/info de uma venda da conta CPF com DC-e)
  let(:covered) do
    { status: "COVERED", sub_status: "", documents: [
      { dce_key: "69895886", document_type: "DCE", status: "authorized",
        files: [ { location: "/mlb/order/2000020414357586/dce/info/69895886?doctype=pdf", format: "pdf" },
                 { location: "/mlb/order/2000020414357586/dce/info/69895886?doctype=xml", format: "xml" },
                 { location: "/mlb/order/2000020414357586/dce/info/69895886?doctype=json", format: "json" } ] },
      { dce_key: "ba67", document_type: "CTE", status: "authorized",
        files: [ { location: "/x?doctype=pdf", format: "pdf" } ] } ] }.to_json
  end
  let(:none) { { status: 404, body: { error: "not_found", message: '{"coverages":[]}' }.to_json } }

  before do
    allow(Ml::OAuth).to receive(:refresh!)
    MlOrder.create!(order_id: 2000020414357586, ml_account: account, status: "paid", date_created: 1.day.ago, shipping_id: 48923955877,
                    shipment: { "status" => "ready_to_ship", "substatus" => "invoice_pending" }, shipment_synced_at: Time.current)
  end

  it "confirmada a DC-e, relê o envio já (sem esperar a rodada), de novo a cada 5 s enquanto o ML gera o CT-e" do
    stub_request(:get, info_url).to_return(none, { status: 200, body: covered })
    stub_request(:post, emit_url).to_return(status: 200, body: { id: "c1" }.to_json)

    expect { described_class.process!(emission) }.to have_enqueued_job(Ml::ShipmentRefreshJob)
      .with(account.id, [ 48923955877 ], wait_while: %w[invoice_pending waiting_for_carrier_authorization])
  end

  it "confere no ML, emite uma vez, guarda a cobertura e, confirmada, os documentos; pede a releitura do envio" do
    stub_request(:get, info_url).to_return(none, { status: 200, body: covered })
    post = stub_request(:post, emit_url).to_return(status: 200, body: { id: "94e95c5f-aaaa" }.to_json)

    described_class.process!(emission)

    expect(post).to have_been_requested.once
    expect(emission.reload).to have_attributes(status: "emitida", coverage_id: "94e95c5f-aaaa", ml_status: "COVERED", dce_key: "69895886",
                                               requested_at: be_present, emitted_at: be_present)
    expect(emission.files).to eq([ { document: "DCE", key: "69895886", format: "pdf" }, { document: "DCE", key: "69895886", format: "xml" },
                                   { document: "CTE", key: "ba67", format: "pdf" } ])
    expect(MlOrder.find(2000020414357586).shipment_synced_at).to be_nil
  end

  it "se o ML já tem a DC-e (emitida no site), só registra, sem chamar a emissão" do
    stub_request(:get, info_url).to_return(status: 200, body: covered)
    post = stub_request(:post, emit_url)

    described_class.process!(emission)

    expect(post).not_to have_been_requested
    expect(emission.reload.status).to eq("emitida")
  end

  it "ainda processando no ML: continua 'processando' e o job consulta de novo, sem emitir outra vez" do
    stub_request(:get, info_url).to_return(none, { status: 200, body: { status: "pending", documents: [] }.to_json }, { status: 200, body: covered })
    post = stub_request(:post, emit_url).to_return(status: 200, body: { id: "c1" }.to_json)

    described_class.process!(emission)
    expect(emission.reload).to have_attributes(status: "processando", checks: 1, ml_status: "pending")

    described_class.process!(emission)
    expect(post).to have_been_requested.once
    expect(emission.reload.status).to eq("emitida")
  end

  it "erro do ML vira mensagem na emissão (a venda pode ser tentada de novo)" do
    stub_request(:get, info_url).to_return(none)
    stub_request(:post, emit_url).to_return(status: 500, body: { message: "fiscal error" }.to_json)

    described_class.process!(emission)

    expect(emission.reload).to have_attributes(status: "erro", error: start_with("Erro fiscal no Mercado Livre (500)"))
    expect(MlDceEmission.blocking.count).to eq(0)
  end

  it "DC-e recusada pelo ML (rejected) vira erro com o motivo" do
    rejected = { status: "error", documents: [ { document_type: "DCE", status: "rejected", error: { code: "E1", message: "Peso inválido" } } ] }.to_json
    stub_request(:get, info_url).to_return(none, { status: 200, body: rejected })
    stub_request(:post, emit_url).to_return(status: 200, body: { id: "c1" }.to_json)

    described_class.process!(emission)

    expect(emission.reload).to have_attributes(status: "erro", error: "O Mercado Livre recusou a DC-e: Peso inválido")
  end

  it "aceita também o formato do exemplo da documentação (status completed, documento NFe, error vazio)" do
    doc_example = { status: "completed", sub_status: "issued", documents: [
      { dce_key: "doc-789", document_type: "NFe", status: "issued", files: [ { location: "https://x", format: "pdf" } ],
        error: { code: "", message: "" } } ] }.to_json
    stub_request(:get, info_url).to_return(none, { status: 200, body: doc_example })
    stub_request(:post, emit_url).to_return(status: 200, body: { id: "94e95c5fc1356f8e4c2bf779dce40000" }.to_json)

    described_class.process!(emission)

    expect(emission.reload).to have_attributes(status: "emitida", dce_key: "doc-789", coverage_id: "94e95c5fc1356f8e4c2bf779dce40000")
    expect(emission.files).to eq([ { document: "NFe", key: "doc-789", format: "pdf" } ])
  end

  it "LUNNA_ML_DCE_WRITES=off: nada é enviado ao ML" do
    stub_request(:get, info_url).to_return(none)
    post = stub_request(:post, emit_url)

    ClimateControl.modify(LUNNA_ML_DCE_WRITES: "off") { described_class.process!(emission) } if defined?(ClimateControl)
    unless defined?(ClimateControl)
      begin
        ENV["LUNNA_ML_DCE_WRITES"] = "off"
        described_class.process!(emission)
      ensure
        ENV.delete("LUNNA_ML_DCE_WRITES")
      end
    end

    expect(post).not_to have_been_requested
    expect(emission.reload).to have_attributes(status: "erro", error: include("LUNNA_ML_DCE_WRITES=off"))
  end

  it "o job consulta de novo a cada 5 s enquanto o ML não confirma" do
    stub_request(:get, info_url).to_return(none, { status: 200, body: { status: "pending" }.to_json })
    stub_request(:post, emit_url).to_return(status: 200, body: { id: "c1" }.to_json)

    expect { Ml::DceEmissionJob.perform_now(emission.id) }.to have_enqueued_job(Ml::DceEmissionJob).with(emission.id)
  end
end
