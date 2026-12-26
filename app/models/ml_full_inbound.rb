# Envio ao Full registrado no Lunna (26/12/2026). lines: [{item_id, sku, title, inventory_id, quantity, received}].
# Enquanto "a_caminho", o que falta chegar (quantity − received) é descontado da sugestão do "Montar envio Full".
class MlFullInbound < ApplicationRecord
  STATUSES = %w[a_caminho recebido cancelado expirado].freeze
  EXPIRES_AFTER = 60.days

  belongs_to :ml_account
  belongs_to :user, optional: true

  validates :status, inclusion: { in: STATUSES }
  validates :sent_at, presence: true

  scope :a_caminho, -> { where(status: "a_caminho") }

  # unidades a caminho por anúncio (item_id) nos envios em aberto da conta
  def self.in_transit(account)
    a_caminho.where(ml_account_id: account.id).pluck(:lines).flatten.each_with_object(Hash.new(0)) do |l, out|
      left = l["quantity"].to_i - l["received"].to_i
      out[l["item_id"]] += left if left.positive?
    end
  end

  def units = lines.sum { |l| l["quantity"].to_i }
  def received_units = lines.sum { |l| [ l["received"].to_i, l["quantity"].to_i ].min }
  def in_transit_units = units - received_units

  def as_json(*)
    { id: id, reference: reference, status: status, sent_at: sent_at, expected_at: expected_at, checked_at: checked_at, closed_at: closed_at,
      units: units, received: received_units, in_transit: status == "a_caminho" ? in_transit_units : 0,
      lines: lines.map { |l| l.slice("item_id", "sku", "title", "inventory_id", "quantity", "received") } }
  end
end
