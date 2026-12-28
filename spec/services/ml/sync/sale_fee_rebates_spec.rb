require "rails_helper"

RSpec.describe Ml::Sync::SaleFeeRebates do
  let(:account) { create(:ml_account) }
  let(:client) { Ml::Client.new(access_token: "tok", sleeper: ->(_) { }) }
  let(:url) { %r{https://api.mercadolibre.com/billing/integration/group/ML/order/details} }

  def order(id, created: 1.day.ago)
    MlOrder.create!(order_id: id, ml_account: account, status: "paid", date_created: created)
  end

  def result(id, gross:, net:, rebate:)
    { order_id: id, sale_fee: { gross: gross, net: net, rebate: rebate, discount: 0.0, discount_reason: nil }, details: [] }
  end

  it "grava a tarifa cheia e o rebate de cada pedido, em lote" do
    order(2000020456672632)
    order(11)
    stub = stub_request(:get, url).with { |req| req.uri.query_values["order_ids"].split(",").sort == %w[11 2000020456672632] }
      .to_return(status: 200, body: { results: [ result(2000020456672632, gross: 22.22, net: 15.81, rebate: 6.41),
                                                 result(11, gross: 12.0, net: 12.0, rebate: 0.0) ] }.to_json)

    res = described_class.call(client, account)

    expect(stub).to have_been_requested.once
    expect(res.count).to eq(2)
    expect(MlOrder.find(2000020456672632)).to have_attributes(sale_fee_gross: 22.22, sale_fee_rebate: 6.41, fee_rebate_synced_at: be_present)
    expect(MlOrder.find(11)).to have_attributes(sale_fee_rebate: 0, fee_rebate_synced_at: be_present)
    expect(res.remaining).to eq(0)
  end

  it "pedido que o faturamento ainda não traz espera para tentar de novo; venda antiga sem faturamento fica com rebate 0" do
    order(1, created: 1.hour.ago)
    order(2, created: 20.days.ago)
    stub_request(:get, url).to_return(status: 200, body: { results: [] }.to_json)

    res = described_class.call(client, account)

    expect(MlOrder.find(1)).to have_attributes(fee_rebate_synced_at: nil, fee_rebate_checked_at: be_present)
    expect(MlOrder.find(2)).to have_attributes(sale_fee_rebate: 0, fee_rebate_synced_at: be_present)
    expect(res.remaining).to eq(1)
    expect(described_class.due(account)).to be_empty # tentado há pouco
  end

  it "erro do ML vira nota e não marca nada" do
    order(1)
    stub_request(:get, url).to_return(status: 403, body: "{}")

    res = described_class.call(client, account)

    expect(res.notes.first).to include("rebate da tarifa")
    expect(MlOrder.find(1).fee_rebate_checked_at).to be_nil
  end

  it "vários lotes com pausa entre eles" do
    stub_const("#{described_class}::BATCH", 1)
    order(1)
    order(2, created: 2.days.ago)
    stub_request(:get, url).to_return { |req|
      id = req.uri.query_values["order_ids"].to_i
      { status: 200, body: { results: [ result(id, gross: 10, net: 8, rebate: 2) ] }.to_json }
    }
    pauses = []

    res = described_class.call(client, account, batches: 5, sleeper: ->(s) { pauses << s })

    expect(res.count).to eq(2)
    expect(pauses).to eq([ 15 ])
  end

  it "no backfill, o limite de chamadas (429 que o ML devolve como 400) espera e tenta o mesmo lote de novo" do
    order(1)
    limited = { status: 400, body: { status: 400, message: "Error getting data from [REPORTING_CORE_API][ML_DETAILS_BY_ORDER][429]" }.to_json }
    ok = { status: 200, body: { results: [ result(1, gross: 10, net: 8, rebate: 2) ] }.to_json }
    stub_request(:get, url).to_return(limited, ok)
    pauses = []

    res = described_class.call(client, account, batches: 3, sleeper: ->(s) { pauses << s })

    expect(res.count).to eq(1)
    expect(pauses).to eq([ 60 ])
    expect(res.notes).to be_empty
  end
  it "renova o cliente antes de cada lote (renew) e usa o token novo" do
    order(1, created: 1.day.ago)
    order(2, created: 2.days.ago)
    stub_const("#{described_class}::BATCH", 1)
    tokens = []
    stub_request(:get, url).to_return { |req|
      tokens << req.headers["Authorization"]
      id = req.uri.query_values["order_ids"].to_i
      { status: 200, body: { results: [ result(id, gross: 10, net: 8, rebate: 2) ] }.to_json }
    }
    fresh = %w[novo1 novo2].map { |t| Ml::Client.new(access_token: t, sleeper: ->(_) { }) }

    res = described_class.call(client, account, batches: 5, sleeper: ->(_) { }, renew: -> { fresh.shift })

    expect(res.count).to eq(2)
    expect(tokens).to eq([ "Bearer novo1", "Bearer novo2" ])
  end

  it "token recusado (401) volta marcado como unauthorized, com o que já foi lido gravado" do
    order(1, created: 1.day.ago)
    order(2, created: 2.days.ago)
    stub_const("#{described_class}::BATCH", 1)
    ok = { status: 200, body: { results: [ result(1, gross: 10, net: 8, rebate: 2) ] }.to_json }
    stub_request(:get, url).to_return(ok, { status: 401, body: { message: "invalid access token" }.to_json })

    res = described_class.call(client, account, batches: 5, sleeper: ->(_) { })

    expect(res.count).to eq(1)
    expect(res.unauthorized).to be(true)
    expect(res.notes.first).to include("401")
  end
end
