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
end
