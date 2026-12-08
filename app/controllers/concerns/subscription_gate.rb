# Empresa sem acesso (teste vencido sem pagamento, assinatura cancelada ou bloqueada pelo administrador do Lunna):
# a API responde 402 com code "assinatura_inativa" e o front leva para a tela de assinatura. Ficam liberados: quem
# sou eu, sair, a própria assinatura e o painel do administrador do Lunna. Nenhum dado é apagado.
module SubscriptionGate
  extend ActiveSupport::Concern

  ALLOWED = %w[me sessions subscription].freeze

  included do
    before_action :require_active_subscription!
  end

  private

  def require_active_subscription!
    company = Current.company
    return if company.nil? || company.access?
    return if ALLOWED.include?(controller_name) || self.class.module_parent == Admin

    render json: { errors: [ "Assinatura inativa. Regularize em Assinatura para voltar a usar o Lunna." ], code: "assinatura_inativa" },
           status: :payment_required
  end
end
