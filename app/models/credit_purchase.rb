# Compra de um pacote de créditos pelo Asaas (Pix ou cartão). Os créditos entram quando o Asaas confirma o pagamento.
class CreditPurchase < ApplicationRecord
  STATUSES = %w[pendente paga cancelada estornada].freeze
  BILLING_TYPES = %w[PIX CREDIT_CARD].freeze
  belongs_to :company
  belongs_to :user, optional: true
  has_one :credit_lot, dependent: :nullify

  validates :status, inclusion: { in: STATUSES }
  validates :billing_type, inclusion: { in: BILLING_TYPES }
end
