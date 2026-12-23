# Um lote de créditos para imagens com IA (compra, assinatura, teste ou cortesia), com o que sobrou e o vencimento.
class CreditLot < ApplicationRecord
  SOURCES = %w[compra assinatura teste cortesia].freeze
  belongs_to :company
  belongs_to :credit_purchase, optional: true
  belongs_to :created_by, class_name: "User", optional: true

  validates :source, inclusion: { in: SOURCES }
  validates :credits, numericality: { only_integer: true, greater_than: 0 }

  scope :usable, ->(now = Time.current) { where("remaining > 0").where("expires_at > ?", now) }
end
