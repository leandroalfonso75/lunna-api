# GET /api/subscription → situação da assinatura da empresa (qualquer usuário logado, mesmo sem acesso).
# O pagamento (Asaas) entra na etapa 4; por ora a tela mostra a situação, o plano e o fim do teste.
class SubscriptionController < ApplicationController
  def show
    render json: { subscription: subscription_payload(Current.company), plan: plan_payload(Plan.current) }
  end
end
