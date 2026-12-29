# Coluna "Vendas" de Anúncios e da Curva ABC (29/12/2026, pedido do dono): a mesma fonte e a mesma regra nas duas telas.
# Unidades vendidas (o padrão do Lunna: item_metrics também conta unidades).
# - total: `ml_items.sold_quantity`, o total do Mercado Livre desde a criação do anúncio (os pedidos importados só começam
#   em dez/2025). Conferido em 29/12/2026: é o número exato (não por faixa) para o dono do anúncio, conta unidades, soma as
#   variações do anúncio e inclui parte das vendas canceladas (ex.: 503 = 473 pagas + 29 canceladas + 1 reembolso parcial).
#   Cada anúncio tem o seu (catálogo e tradicional contam separado).
# - 30d: `item_metrics.units_30d`, unidades dos pedidos pagos dos últimos 30 dias completos (até ontem, fuso de São Paulo),
#   a mesma conta da Curva ABC; não depende de filtro da tela.
module Painel
  module SalesColumn
    def self.payload(sold_quantity, units_30d) = { sales_total: sold_quantity, sales_30d: units_30d.to_i }
  end
end
