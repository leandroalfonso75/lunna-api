require "rails_helper"

RSpec.describe Ml::SaleFeeRebatesBackfillJob do
  include ActiveJob::TestHelper

  let(:account) { create(:ml_account) }

  before { allow(Ml::OAuth).to receive(:refresh!) }

  it "lê os lotes e se reagenda enquanto houver vendas a ler" do
    MlOrder.create!(order_id: 1, ml_account: account, status: "paid", date_created: 1.day.ago)
    MlOrder.create!(order_id: 2, ml_account: account, status: "paid", date_created: 2.days.ago)
    stub_const("Ml::Sync::SaleFeeRebates::BATCH", 1)
    stub_const("#{described_class}::BATCHES_PER_RUN", 1)
    stub_request(:get, %r{/billing/integration/group/ML/order/details}).to_return { |req|
      id = req.uri.query_values["order_ids"].to_i
      { status: 200, body: { results: [ { order_id: id, sale_fee: { gross: 10, net: 8, rebate: 2 } } ] }.to_json }
    }

    expect { described_class.perform_now(account.id) }.to have_enqueued_job(described_class).with(account.id, since: nil)
    expect(MlOrder.where.not(fee_rebate_synced_at: nil).count).to eq(1)
  end
  it "renova o token antes de cada lote da rodada" do
    MlOrder.create!(order_id: 1, ml_account: account, status: "paid", date_created: 1.day.ago)
    MlOrder.create!(order_id: 2, ml_account: account, status: "paid", date_created: 2.days.ago)
    stub_const("Ml::Sync::SaleFeeRebates::BATCH", 1)
    stub_const("Ml::Sync::SaleFeeRebates::PAUSE", 0)
    stub_request(:get, %r{/billing/integration/group/ML/order/details}).to_return { |req|
      id = req.uri.query_values["order_ids"].to_i
      { status: 200, body: { results: [ { order_id: id, sale_fee: { gross: 10, net: 8, rebate: 2 } } ] }.to_json }
    }

    described_class.perform_now(account.id)

    # uma vez para o cliente inicial e uma antes de cada um dos 2 lotes
    expect(Ml::OAuth).to have_received(:refresh!).with(account).exactly(3).times
    expect(MlOrder.where.not(fee_rebate_synced_at: nil).count).to eq(2)
  end

  it "token recusado (401): marca o token como vencido e se reagenda para renovar, até 3 vezes seguidas" do
    MlOrder.create!(order_id: 1, ml_account: account, status: "paid", date_created: 1.day.ago)
    stub_request(:get, %r{/billing/integration/group/ML/order/details}).to_return(status: 401, body: { message: "invalid access token" }.to_json)

    expect { described_class.perform_now(account.id) }
      .to have_enqueued_job(described_class).with(account.id, since: nil, auth_retries: 1)
    expect(account.reload.expires_at).to be <= Time.current

    expect { described_class.perform_now(account.id, auth_retries: 3) }.not_to have_enqueued_job(described_class)
  end
end
