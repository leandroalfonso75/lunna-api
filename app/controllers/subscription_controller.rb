# Assinatura da empresa (abre mesmo com a assinatura inativa; ver SubscriptionGate).
#   GET  /api/subscription          → situação, plano, cartão cadastrado e as últimas cobranças (lidas do Asaas)
#   POST /api/subscription/card     → cadastra ou troca o cartão (administrador; dados vão direto ao Asaas)
#   POST /api/subscription/refresh  → relê a situação no Asaas
#   POST /api/subscription/cancel   → cancela a assinatura (administrador): para as cobranças no Asaas; o acesso segue
#                                     até o fim do período pago (ou do teste); os dados ficam; reativa cadastrando o cartão
class SubscriptionController < ApplicationController
  before_action :require_admin!, only: [ :card, :cancel ]

  def show
    payments = []
    begin
      _sub, payments = Billing::Sync.call(Current.company.subscription) if billing_ready?
    rescue Asaas::Error => e
      Rails.logger.warn("Assinatura: não li o Asaas (#{e.message})")
    end
    render json: payload(payments)
  end

  def card
    Billing::Subscribe.new(Current.company, user: Current.user, remote_ip: request.remote_ip).call(card_params)
    Current.company.reload
    render json: payload(fetch_payments)
  rescue Billing::Subscribe::Invalid, Asaas::Error => e
    render_errors([ e.message ], status: :unprocessable_content)
  end

  def refresh
    payments = billing_ready? ? Billing::Sync.call(Current.company.subscription).last : []
    Current.company.reload
    render json: payload(payments)
  rescue Asaas::Error => e
    render_errors([ e.message ], status: :unprocessable_content)
  end

  def cancel
    subscription = Current.company.subscription
    unless subscription&.cancelable?
      return render_errors([ "Não há assinatura ativa para cancelar." ], status: :unprocessable_content)
    end

    Billing::Cancel.call(subscription) if Asaas::Client.configured?
    subscription.update!(status: "canceled", canceled_at: Time.current)
    Current.company.reload
    render json: payload([])
  rescue Asaas::Error => e
    render_errors([ "Não foi possível cancelar a cobrança agora: #{e.message}" ], status: :unprocessable_content)
  end

  private

  def billing_ready? = Asaas::Client.configured? && Current.company.subscription&.provider_subscription_id.present?

  def fetch_payments
    billing_ready? ? Asaas::Client.new.subscription_payments(Current.company.subscription.provider_subscription_id) : []
  rescue Asaas::Error
    []
  end

  def card_params
    params.permit(*Billing::Subscribe::CARD_FIELDS, *Billing::Subscribe::HOLDER_FIELDS).to_h.symbolize_keys
  end

  def payload(payments)
    {
      subscription: subscription_payload(Current.company),
      plan: plan_payload(Plan.current),
      billing_configured: Asaas::Client.configured?,
      payments: payments.first(12).map do |p|
        { id: p["id"], due_date: p["dueDate"], value: p["value"].to_f, status: p["status"], invoice_url: p["invoiceUrl"],
          receipt_url: p["transactionReceiptUrl"] }
      end
    }
  end
end
