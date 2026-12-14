# PEPS (primeiro que entra, primeiro que sai) dos lançamentos do Lunna (14/12/2026): cada entrada vira uma camada com o
# seu custo; saídas consomem as camadas mais antigas; balanço ajusta o saldo (para cima: nova camada com o custo
# informado ou o da última entrada; para baixo: consome como saída). Custo do produto = o da camada mais antiga que
# ainda tem saldo (mesma regra do custo PEPS do Olist que o Lunna já mostra); sem saldo, o da última entrada.
module Stock
  class Fifo
    Result = Struct.new(:balance, :unit_cost, :stock_value, :layers, :last_entry_cost, :shortfall, keyword_init: true)

    def self.call(movements) = new(movements).call

    def initialize(movements)
      @movements = movements.sort_by { |m| [ m.moved_on, m.id || 0 ] }
    end

    def call
      layers = [] # [[qtd, custo]]
      last_cost = nil
      shortfall = 0.0
      @movements.each do |m|
        qty = m.quantity.to_f
        case m.kind
        when "E"
          last_cost = m.unit_cost.to_f
          layers << [ qty, last_cost ]
        when "S"
          shortfall += consume(layers, qty)
        when "B"
          current = layers.sum(&:first)
          if qty > current
            cost = m.unit_cost.presence&.to_f || last_cost || layers.last&.last || 0.0
            last_cost = cost if m.unit_cost.present?
            layers << [ qty - current, cost ]
          elsif qty < current
            consume(layers, current - qty)
          end
        end
        m.balance_after = layers.sum(&:first).round(3) if m.respond_to?(:balance_after=)
      end
      balance = layers.sum(&:first).round(3)
      Result.new(balance: balance, unit_cost: layers.first&.last || last_cost, stock_value: layers.sum { |q, c| q * c }.round(2),
                 layers: layers.map { |q, c| { quantity: q.round(3), unit_cost: c } }, last_entry_cost: last_cost, shortfall: shortfall.round(3))
    end

    private

    # tira `qty` das camadas mais antigas; devolve o que faltou (saída maior que o saldo)
    def consume(layers, qty)
      while qty.positive? && layers.any?
        take = [ layers.first[0], qty ].min
        layers.first[0] -= take
        qty -= take
        layers.shift if layers.first[0] <= 0.0000001
      end
      qty
    end
  end
end
