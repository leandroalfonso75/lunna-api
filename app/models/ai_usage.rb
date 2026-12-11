# Uma chamada paga de IA (texto/visão) feita pela chave única do Lunna, com a empresa que usou e o custo real.
class AiUsage < ApplicationRecord
  belongs_to :company, optional: true
end
