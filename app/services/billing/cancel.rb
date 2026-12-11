# Cancela a assinatura no Asaas (excluir conta; administrador do Lunna cancelando ou dando cortesia). Sem assinatura no
# Asaas, não faz nada. Falha do Asaas sobe como Asaas::Error: quem chama decide (excluir conta não prossegue).
module Billing
  module Cancel
    module_function

    def call(subscription, client: nil)
      return if subscription&.provider_subscription_id.blank?

      (client || Asaas::Client.new).cancel_subscription(subscription.provider_subscription_id)
      subscription.update!(provider_subscription_id: nil)
    end
  end
end
