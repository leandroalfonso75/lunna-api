# Aplica à assinatura do Lunna uma cobrança do Asaas (vinda do aviso/webhook ou da releitura em Billing::Sync).
#   paga (CONFIRMED/RECEIVED)            → ativa; período pago até o próximo vencimento
#   vencida ou cartão recusado            → já pagou antes: "pagamento em atraso" (acesso continua, o Asaas tenta de novo
#                                           e avisa o cliente); nunca pagou: continua em teste (vencido = sem acesso)
#   estornada/chargeback                  → pagamento em atraso
# Cancelada pelo administrador do Lunna ou cortesia não muda por cobrança.
module Billing
  module ApplyPayment
    PAID = %w[CONFIRMED RECEIVED RECEIVED_IN_CASH].freeze
    FAILED = %w[OVERDUE].freeze
    REVERSED = %w[REFUNDED CHARGEBACK_REQUESTED CHARGEBACK_DISPUTE AWAITING_CHARGEBACK_REVERSAL].freeze
    BONUS_GRACE = 7.days

    module_function

    # event: nome do evento do webhook (opcional; ex.: PAYMENT_CREDIT_CARD_CAPTURE_REFUSED não muda o status da cobrança)
    def call(subscription, payment, event: nil, next_due_date: nil)
      return subscription if %w[canceled courtesy].include?(subscription.status)

      status = payment["status"].to_s
      # Cartão: só de cobrança paga (a pendente pode guardar o cartão de antes de uma troca).
      card = PAID.include?(status) ? (payment["creditCard"] || {}) : {}
      subscription.card_last4 = card["creditCardNumber"] if card["creditCardNumber"].present?
      subscription.card_brand = card["creditCardBrand"] if card["creditCardBrand"].present?
      subscription.last_payment_status = status
      subscription.last_payment_at = Time.current

      if PAID.include?(status)
        subscription.status = "active"
        subscription.last_payment_error = nil
        subscription.current_period_ends_at = period_end(subscription, payment, next_due_date)
        grant_credits(subscription, payment)
      elsif event == "PAYMENT_CREDIT_CARD_CAPTURE_REFUSED" || FAILED.include?(status) || REVERSED.include?(status)
        subscription.last_payment_error = event == "PAYMENT_CREDIT_CARD_CAPTURE_REFUSED" || status == "OVERDUE" ?
          "O cartão foi recusado ou a cobrança venceu sem pagamento. Cadastre outro cartão." : "O pagamento foi estornado."
        subscription.status = "past_due" if subscription.current_period_ends_at.present? || subscription.status == "active"
      end
      subscription.save!
      subscription
    end

    # Créditos para imagens com IA que vêm com a assinatura (22/12/2026): a cada mês pago (mensal) ou ano pago (anual),
    # uma vez por cobrança do Asaas.
    def grant_credits(subscription, payment)
      settings = PlatformSetting.current
      annual = subscription.cycle == "annual"
      qty = annual ? settings.credit_annual : settings.credit_monthly
      return if payment["id"].blank? || qty.to_i <= 0

      # primeira cobrança paga: o bônus entra 7 dias depois da assinatura (23/12/2026)
      unless subscription.company.credit_lots.exists?(source: "assinatura")
        Credits::SubscriptionBonusJob.set(wait: BONUS_GRACE).perform_later(subscription.id, payment["id"].to_s, qty.to_i, annual)
        return
      end

      Credits::Ledger.grant!(subscription.company, qty, source: "assinatura", reference: "asaas:#{payment['id']}",
                                                         description: "Assinatura #{annual ? 'anual' : 'mensal'}: #{qty} créditos #{annual ? 'do ano' : 'do mês'}")
    end

    # Até quando está pago: o próximo vencimento da assinatura no Asaas, ou o vencimento desta cobrança + 1 ciclo.
    def period_end(subscription, payment, next_due_date)
      date = next_due_date.presence || begin
        due = Date.parse(payment["dueDate"].to_s)
        subscription.cycle == "annual" ? due.next_year : due.next_month
      end
      Date.parse(date.to_s).in_time_zone("America/Sao_Paulo").end_of_day
    rescue Date::Error
      nil
    end
  end
end
