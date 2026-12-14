require "rails_helper"

RSpec.describe Fx::UsdBrl do
  before { described_class.reset! }
  after { described_class.reset! }

  let(:ptax) { /olinda\.bcb\.gov\.br/ }
  let(:awesome) { "https://economia.awesomeapi.com.br/json/last/USD-BRL" }

  around do |ex|
    old = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    ex.run
  ensure
    Rails.cache = old
  end

  it "usa a PTAX de venda do Banco Central (último dia útil) e busca uma vez por dia" do
    req = stub_request(:get, ptax).to_return(status: 200, body: { value: [ { cotacaoCompra: 5.70, cotacaoVenda: 5.7407, dataHoraCotacao: "2026-12-11 13:05:21.123" } ] }.to_json)

    expect(described_class.info).to eq(rate: 5.7407, date: "2026-12-11", source: "PTAX (Banco Central)")
    expect(described_class.rate).to eq(5.7407)
    expect(req).to have_been_requested.once
  end

  it "BCB fora do ar: usa a AwesomeAPI; sem nenhuma, a última que deu certo e, sem nada, nil" do
    stub_request(:get, ptax).to_return(status: 500)
    stub_request(:get, awesome).to_return(status: 500).then.to_return(status: 200, body: { USDBRL: { ask: "5.9" } }.to_json)

    expect(described_class.rate).to be_nil
    expect(described_class.rate).to eq(5.9)
  end
end
