# Referência da redução de margem de um anúncio em Promoções. Era da regra anterior de escolha das promoções, retirada
# em 27/12/2026: a tabela e os dados ficam no banco, sem uso; o código que a usava pode ser recuperado pelo git
# (Painel::PromotionDropRef, no commit anterior à retirada).
class MlPromotionDropRef < ApplicationRecord
  SOURCES = %w[inicial automacao manual].freeze

  belongs_to :ml_account
  belongs_to :user, optional: true

  validates :item_id, :margin_pct, :set_at, :key, presence: true
  validates :source, inclusion: { in: SOURCES }
end
