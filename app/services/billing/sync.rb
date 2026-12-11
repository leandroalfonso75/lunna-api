# Relê no Asaas a assinatura e as cobranças e aplica a mais recente (Billing::ApplyPayment). Usada pelo botão
# "Atualizar situação" e depois de cadastrar o cartão: o Lunna fica certo mesmo se um aviso (webhook) se perder.
module Billing
  module Sync
    module_function

    # => [subscription, payments (hashes do Asaas, mais novas primeiro)]
    def call(subscription, client: Asaas::Client.new)
      return [ subscription, [] ] if subscription.provider_subscription_id.blank?

      remote = client.subscription(subscription.provider_subscription_id)
      payments = client.subscription_payments(subscription.provider_subscription_id).sort_by { |p| p["dueDate"].to_s }.reverse
      if remote["status"] == "INACTIVE" || remote["deleted"]
        subscription.update!(status: "canceled", canceled_at: subscription.canceled_at || Time.current) unless subscription.status == "courtesy"
      elsif (latest = relevant(payments))
        ApplyPayment.call(subscription, latest, next_due_date: remote["nextDueDate"])
      end
      [ subscription, payments ]
    end

    # A cobrança que decide: a última paga ou com problema; ignorando as futuras ainda pendentes quando já houve uma paga.
    def relevant(payments)
      payments.find { |p| (ApplyPayment::PAID + ApplyPayment::FAILED + ApplyPayment::REVERSED).include?(p["status"]) } || payments.first
    end
  end
end
