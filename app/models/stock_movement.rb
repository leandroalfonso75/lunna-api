# Lançamento de estoque no Lunna (empresa com custo e estoque controlados no Lunna, 14/12/2026). Mesmos tipos do Olist:
# E entrada (com custo unitário), S saída, B balanço (define o saldo). O custo do produto sai por PEPS (Stock::Fifo).
class StockMovement < ApplicationRecord
  KINDS = { "E" => "Entrada", "S" => "Saída", "B" => "Balanço" }.freeze

  belongs_to :company
  belongs_to :catalog_product
  belongs_to :user, optional: true
  belongs_to :ml_account, optional: true

  validates :kind, inclusion: { in: KINDS.keys }
  validates :quantity, numericality: { greater_than_or_equal_to: 0 }
  validates :quantity, numericality: { greater_than: 0 }, unless: -> { kind == "B" }
  validates :unit_cost, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :unit_cost, presence: { message: "é obrigatório na entrada" }, if: -> { kind == "E" }
  validates :moved_on, presence: true

  scope :for_slot, ->(key) { where(variation_key: key.presence) }
  scope :chronological, -> { order(:moved_on, :id) }
end
