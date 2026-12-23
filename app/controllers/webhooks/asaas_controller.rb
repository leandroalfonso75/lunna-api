# POST /webhooks/asaas (público): avisos do Asaas sobre cobranças e assinaturas do Lunna.
# Autenticação: header asaas-access-token igual a ASAAS_WEBHOOK_TOKEN (configurado no painel do Asaas, nunca a API key).
# Cada evento é processado uma vez (billing_events, pelo id). Responde 200 mesmo quando o evento não interessa: o Asaas
# pausa a fila de avisos se receber erros seguidos.
module Webhooks
  class AsaasController < ApplicationController
    skip_before_action :authenticate!

    def create
      expected = ENV["ASAAS_WEBHOOK_TOKEN"].to_s
      given = request.headers["asaas-access-token"].to_s
      unless expected.present? && ActiveSupport::SecurityUtils.secure_compare(given, expected)
        return render_errors([ "não autorizado" ], status: :unauthorized)
      end

      event_id = params[:id].to_s
      return head :ok if event_id.blank? || BillingEvent.exists?(provider: "asaas", provider_event_id: event_id)

      payload = request.request_parameters.except("controller", "action")
      record = BillingEvent.create!(provider: "asaas", provider_event_id: event_id, event: params[:event].to_s, payload: payload)
      handle_event(record, payload)
      head :ok
    rescue ActiveRecord::RecordNotUnique
      head :ok
    end

    private

    def handle_event(record, payload)
      payment = payload["payment"]
      # compra de créditos para imagens com IA (22/12/2026): cobrança avulsa, sem assinatura
      if payment.is_a?(Hash) && (purchase = CreditPurchase.find_by(provider_payment_id: payment["id"].to_s))
        Credits::Purchase.apply(purchase, payment)
        return record.update!(processed_at: Time.current)
      end
      # implantação cobrada à parte pelo Painel do Lunna (23/12/2026)
      if payment.is_a?(Hash) && (impl = Subscription.find_by(implementation_payment_id: payment["id"].to_s))
        impl.update!(implementation_status: payment["status"].to_s)
        return record.update!(processed_at: Time.current, subscription_id: impl.id)
      end
      remote_subscription = payload["subscription"]
      subscription_id = payment.is_a?(Hash) ? payment["subscription"] : (remote_subscription.is_a?(Hash) ? remote_subscription["id"] : nil)
      subscription = subscription_id.present? && Subscription.find_by(provider_subscription_id: subscription_id)
      return record.update!(processed_at: Time.current, error: "assinatura não encontrada") unless subscription

      if payment.is_a?(Hash)
        Billing::ApplyPayment.call(subscription, payment, event: record.event)
      elsif %w[SUBSCRIPTION_DELETED SUBSCRIPTION_INACTIVATED].include?(record.event) && subscription.status != "courtesy"
        subscription.update!(status: "canceled", canceled_at: subscription.canceled_at || Time.current)
      end
      record.update!(processed_at: Time.current, subscription_id: subscription.id)
    rescue StandardError => e
      Rails.logger.error("Webhook Asaas #{record.provider_event_id}: #{e.class}")
      record.update!(error: e.class.name)
    end
  end
end
