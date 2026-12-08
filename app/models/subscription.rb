# Assinatura de uma empresa. Situações:
#   trialing  → teste grátis até trial_ends_at
#   active    → paga e em dia
#   past_due  → cobrança falhou; o Asaas tenta de novo e avisa o cliente; o acesso continua, com aviso
#   canceled  → cancelada (pelo cliente, pelo Asaas ou pelo administrador do Lunna): sem acesso
#   courtesy  → cortesia, sem cobrança (contas anteriores às assinaturas ou liberadas pelo administrador do Lunna)
# Sem acesso, o cliente só vê a tela de assinatura; nada é apagado.
class Subscription < ApplicationRecord
  STATUSES = %w[trialing active past_due canceled courtesy].freeze
  CYCLES = %w[monthly annual].freeze
  LABELS = {
    "trialing" => "Em teste", "active" => "Ativa", "past_due" => "Pagamento em atraso",
    "canceled" => "Cancelada", "courtesy" => "Cortesia"
  }.freeze

  belongs_to :company
  belongs_to :plan, optional: true

  validates :status, inclusion: { in: STATUSES }
  validates :cycle, inclusion: { in: CYCLES }

  def trial_expired? = status == "trialing" && (trial_ends_at.nil? || trial_ends_at <= Time.current)

  def access?
    case status
    when "active", "past_due", "courtesy" then true
    when "trialing" then !trial_expired?
    else false
    end
  end

  def trial_days_left
    return nil unless status == "trialing" && trial_ends_at

    [ ((trial_ends_at - Time.current) / 1.day).ceil, 0 ].max
  end

  def label = LABELS.fetch(status, status)
end
