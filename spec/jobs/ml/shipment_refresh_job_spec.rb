require "rails_helper"

# Releitura na hora do envio depois de DC-e, etiqueta ou nota (28/12/2026).
RSpec.describe Ml::ShipmentRefreshJob do
  include ActiveJob::TestHelper

  let(:account) { create(:ml_account) }
  let(:url) { "https://api.mercadolibre.com/shipments/700" }

  before do
    allow(Ml::OAuth).to receive(:refresh!)
    [ 1, 2 ].each do |id|
      MlOrder.create!(order_id: id, ml_account: account, status: "paid", date_created: 1.day.ago, shipping_id: 700, pack_id: 9,
                      shipment: { "status" => "ready_to_ship", "substatus" => "invoice_pending" }, shipment_synced_at: 1.hour.ago)
    end
    stub_request(:get, "#{url}/costs").to_return(status: 200, body: { senders: [] }.to_json)
    stub_request(:get, "#{url}/sla").to_return(status: 200, body: { status: "on_time" }.to_json)
  end

  def live(substatus) = { status: 200, body: { id: 700, status: "ready_to_ship", substatus: substatus, logistic_type: "xd_drop_off" }.to_json }

  it "relê já e grava em todas as vendas do envio; enquanto o ML não libera, lê de novo em 5 s" do
    stub_request(:get, url).to_return(live("invoice_pending"))

    expect { described_class.perform_now(account.id, [ 700 ], wait_while: %w[invoice_pending]) }
      .to have_enqueued_job(described_class).with(account.id, [ 700 ], wait_while: %w[invoice_pending], attempt: 1)
    expect(MlOrder.where(shipping_id: 700).pluck(:shipment_synced_at)).to all(be > 1.minute.ago)
  end

  it "liberado (ready_to_print): grava e para" do
    stub_request(:get, url).to_return(live("ready_to_print"))

    expect { described_class.perform_now(account.id, [ 700 ], wait_while: %w[invoice_pending]) }.not_to have_enqueued_job(described_class)
    expect(MlOrder.where(shipping_id: 700).map { |o| o.shipment["substatus"] }).to eq(%w[ready_to_print ready_to_print])
  end

  it "desiste depois de ~2 minutos" do
    stub_request(:get, url).to_return(live("invoice_pending"))
    expect { described_class.perform_now(account.id, [ 700 ], wait_while: %w[invoice_pending], attempt: 23) }.not_to have_enqueued_job(described_class)
  end
end
