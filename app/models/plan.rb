# Plano do Lunna (por ora um só, sem limites). Preços mensal e anual definidos pelo administrador do Lunna em /admin;
# enquanto faltar preço o cadastro de novas contas fica fechado.
class Plan < ApplicationRecord
  has_many :subscriptions

  validates :name, presence: true
  # O Asaas não cobra menos de R$ 5,00 no cartão de crédito.
  MIN_PRICE = 5
  validates :monthly_price, :annual_price,
    numericality: { greater_than_or_equal_to: MIN_PRICE, message: "precisa ser de pelo menos R$ 5,00 (mínimo do Asaas para cartão)" },
    allow_nil: true
  validates :trial_days, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 90 }

  def self.current = where(active: true).order(:id).first

  def open_for_signup? = monthly_price.present? && annual_price.present?

  def price_for(cycle) = cycle == "annual" ? annual_price : monthly_price

  # Quanto o anual economiza frente a 12 mensalidades (0 se não economiza ou faltar preço).
  def annual_savings
    return 0 unless open_for_signup?

    [ (monthly_price * 12) - annual_price, 0 ].max
  end
end
