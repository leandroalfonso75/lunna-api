require "rails_helper"

# Envios ao Full a caminho (26/12/2026): registrados no Lunna; a chegada vem das operações de estoque do Full no ML.
RSpec.describe "Envios ao Full a caminho", type: :request do
  let(:company) { create(:company) }
  let(:admin) { create(:user, :admin, company: company) }
  let(:account) { create(:ml_account, company: company) }

  before do
    MlItem.create!(ml_account: account, seller_id: account.seller_id, item_id: "MLB1", title: "Stick A", sku: "S-A", status: "active", price: 1,
                   logistic_type: "fulfillment", inventory_refs: [ { "sku" => "S-A", "inventory_id" => "INV1" } ])
    MlItem.create!(ml_account: account, seller_id: account.seller_id, item_id: "MLB2", title: "Stick B", sku: "S-B", status: "active", price: 1)
  end

  it "registra, lista e fecha à mão; ignora anúncio de outra conta e quantidade zero" do
    post "/api/full_inbounds", params: { account_id: account.id, reference: "Envio 123", lines: [ { item_id: "MLB1", quantity: 6 }, { item_id: "MLB2", quantity: 0 }, { item_id: "MLB999", quantity: 3 } ] },
                               headers: auth_headers(admin), as: :json
    expect(response).to have_http_status(:created)
    expect(json["lines"]).to eq([ { "item_id" => "MLB1", "sku" => "S-A", "title" => "Stick A", "inventory_id" => "INV1", "quantity" => 6, "received" => 0 } ])
    id = json["id"]

    get "/api/full_inbounds", params: { account_id: account.id }, headers: auth_headers(admin)
    expect(json["in_transit"]).to eq(6)
    expect(json["inbounds"].first).to include("reference" => "Envio 123", "status" => "a_caminho", "in_transit" => 6)

    patch "/api/full_inbounds/#{id}", params: { account_id: account.id, status: "cancelado" }, headers: auth_headers(admin), as: :json
    expect(json["status"]).to eq("cancelado")
    expect(MlFullInbound.in_transit(account)).to be_empty

    post "/api/full_inbounds", params: { account_id: account.id, lines: [ { item_id: "MLB2", quantity: 0 } ] }, headers: auth_headers(admin), as: :json
    expect(response).to have_http_status(:unprocessable_entity)
  end

  describe Ml::Sync::FullInbounds do
    let(:client) { instance_double(Ml::Client) }
    let(:now) { Time.zone.parse("2026-12-26 15:00") }

    def op(type, at, available, not_available = [])
      { "type" => type, "date_created" => at, "detail" => { "available_quantity" => available, "not_available_detail" => not_available } }
    end

    it "reparte os recebimentos do mais antigo ao mais novo, fecha o envio todo recebido e expira o muito antigo" do
      old = account.ml_full_inbounds.create!(sent_at: now - 5.days, lines: [ { "item_id" => "MLB1", "inventory_id" => "INV1", "quantity" => 4, "received" => 0 } ])
      newer = account.ml_full_inbounds.create!(sent_at: now - 2.days, lines: [ { "item_id" => "MLB1", "inventory_id" => "INV1", "quantity" => 10, "received" => 0 },
                                                                            { "item_id" => "MLB2", "quantity" => 3, "received" => 0 } ])
      stale = account.ml_full_inbounds.create!(sent_at: now - 70.days, lines: [ { "item_id" => "MLB1", "quantity" => 1, "received" => 0 } ])
      allow(client).to receive(:fulfillment_operations).and_return(
        "paging" => { "total" => 4 },
        "results" => [ op("INBOUND_RECEPTION", "2026-12-20T10:00:00Z", 9), # antes do envio mais antigo: não conta
                       op("SALE_CONFIRMATION", "2026-12-23T10:00:00Z", -1),
                       op("INBOUND_RECEPTION", "2026-12-23T12:00:00Z", 3, [ { "status" => "internal_process", "quantity" => 2 } ]), # 5: 4 do antigo; o resto chegou antes do novo envio
                       op("INBOUND_RECEPTION", "2026-12-25T12:00:00Z", 2) ]
      )
      described_class.call(client, account, now: now)
      expect(old.reload).to have_attributes(status: "recebido")
      expect(newer.reload.status).to eq("a_caminho")
      expect(newer.lines.first["received"]).to eq(2)
      expect(stale.reload.status).to eq("expirado")
      expect(MlFullInbound.in_transit(account)).to eq("MLB1" => 8, "MLB2" => 3)

      described_class.call(client, account, now: now + 5.minutes) # conferido há pouco: não pergunta de novo ao ML
      expect(client).to have_received(:fulfillment_operations).once
    end
  end
end
