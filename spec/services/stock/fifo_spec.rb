require "rails_helper"

# Custo e estoque no Lunna (14/12/2026): PEPS dos lançamentos.
RSpec.describe Stock::Fifo do
  def mv(kind, qty, cost = nil, day = 1) = StockMovement.new(kind: kind, quantity: qty, unit_cost: cost, moved_on: Date.new(2026, 12, day))

  it "saídas consomem as entradas mais antigas; o custo é o da camada mais antiga com saldo" do
    r = described_class.call([ mv("E", 10, 5.0, 1), mv("E", 10, 7.0, 2), mv("S", 12, nil, 3) ])
    expect(r.balance).to eq(8.0)
    expect(r.unit_cost).to eq(7.0)
    expect(r.stock_value).to eq(56.0)
  end

  it "balanço para cima cria camada com o custo informado (ou o da última entrada); para baixo consome" do
    r = described_class.call([ mv("E", 5, 4.0, 1), mv("B", 8, nil, 2) ])
    expect(r.layers).to eq([ { quantity: 5.0, unit_cost: 4.0 }, { quantity: 3.0, unit_cost: 4.0 } ])
    r = described_class.call([ mv("E", 5, 4.0, 1), mv("E", 5, 6.0, 2), mv("B", 3, nil, 3) ])
    expect(r.balance).to eq(3.0)
    expect(r.unit_cost).to eq(6.0)
  end

  it "saída maior que o saldo fica registrada como falta" do
    r = described_class.call([ mv("E", 2, 3.0), mv("S", 5) ])
    expect(r.balance).to eq(0.0)
    expect(r.shortfall).to eq(3.0)
    expect(r.unit_cost).to eq(3.0) # sem saldo: o da última entrada
  end
end
