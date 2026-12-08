# ERPs que uma empresa pode conectar ao Lunna (Configurações › ERP). O Lunna é multi-conta: cada empresa usa o seu.
# Só o Olist (antigo Tiny) tem integração pronta (produtos, estoque e custo PEPS); os demais aparecem como "em breve"
# até ganharem a própria integração. Para incluir um ERP: entrada aqui + conexão (OAuth) + leitura de produtos e custos.
module Erp
  module Providers
    CATALOG = [
      { key: "olist", name: "Olist ERP (Tiny)", available: true,
        description: "Produtos, estoque e custo (PEPS) lidos do Olist a cada 3 minutos." },
      { key: "bling", name: "Bling", available: false,
        description: "Integração em desenvolvimento." },
      { key: "upseller", name: "UpSeller", available: false,
        description: "Integração em desenvolvimento." }
    ].freeze

    # => [{ key:, name:, available:, description:, connection: {...} | nil }]
    def self.for(company)
      CATALOG.map do |provider|
        provider.merge(connection: provider[:key] == "olist" ? Olist::ConnectionPayload.call(company) : nil)
      end
    end
  end
end
