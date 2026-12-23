# Bônus de créditos da primeira cobrança paga da assinatura (23/12/2026, decisão do dono): entra 7 dias depois da
# assinatura (mensal: 20 do 1º mês; anual: os 240). Se nesse prazo a assinatura foi cancelada ou o pagamento estornado,
# não entra. Do 2º mês em diante, o mensal credita na renovação paga (Billing::ApplyPayment).
module Credits
  class SubscriptionBonusJob < ApplicationJob
    queue_as :default

    def perform(subscription_id, payment_id, qty, annual)
      sub = Subscription.find_by(id: subscription_id)
      return unless sub && %w[active past_due].include?(sub.status)
      return if Billing::ApplyPayment::REVERSED.include?(sub.last_payment_status.to_s) && sub.status != "active"

      Credits::Ledger.grant!(sub.company, qty, source: "assinatura", reference: "asaas:#{payment_id}",
                                               description: "Assinatura #{annual ? 'anual' : 'mensal'}: #{qty} créditos #{annual ? 'do ano' : 'do mês'}")
    end
  end
end
