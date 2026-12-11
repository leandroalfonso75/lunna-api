# Cadastra (ou troca) o cartão de crédito da assinatura no Asaas. Primeira vez: cria o cliente e a assinatura no
# cartão com o 1º vencimento no fim do teste (se o teste já acabou, cobra hoje). Depois: só troca o cartão.
# Os dados do cartão vão direto ao Asaas e não ficam no Lunna (só bandeira e 4 últimos dígitos, lidos da cobrança).
module Billing
  class Subscribe
    class Invalid < StandardError; end

    CARD_FIELDS = %i[holder_name number expiry_month expiry_year ccv].freeze
    HOLDER_FIELDS = %i[holder_document postal_code address_number phone].freeze

    def initialize(company, user:, remote_ip:, client: Asaas::Client.new)
      @company = company
      @subscription = company.subscription
      @user = user
      @remote_ip = remote_ip
      @client = client
    end

    def call(params)
      validate!(params)
      card = credit_card(params)
      holder = holder_info(params)

      if @subscription.provider_subscription_id.present?
        @client.update_subscription_card(@subscription.provider_subscription_id, creditCard: card, creditCardHolderInfo: holder, remoteIp: @remote_ip)
      else
        # Assinatura cancelada voltando: a 1ª cobrança é no fim do que já estava pago (ou hoje, se já acabou); o pagamento
        # reativa (Billing::ApplyPayment não mexe em canceladas).
        if @subscription.status == "canceled"
          @subscription.update!(status: "trialing", canceled_at: nil,
                                trial_ends_at: [ @subscription.access_until, Time.current ].compact.max)
        end
        ensure_customer!(holder)
        created = @client.create_subscription(
          customer: @subscription.provider_customer_id, billingType: "CREDIT_CARD", value: price.to_f,
          nextDueDate: first_due_date.iso8601, cycle: @subscription.cycle == "annual" ? "YEARLY" : "MONTHLY",
          description: "Lunna - assinatura #{@subscription.cycle == 'annual' ? 'anual' : 'mensal'}",
          externalReference: @company.id, creditCard: card, creditCardHolderInfo: holder, remoteIp: @remote_ip
        )
        @subscription.update!(provider: "asaas", provider_subscription_id: created["id"], price: price)
      end
      # Mostra o cartão novo já (só bandeira e 4 últimos dígitos).
      @subscription.update!(card_last4: card[:number].last(4), card_brand: brand(card[:number]))
      Sync.call(@subscription, client: @client)
      @subscription.reload
    end

    private

    def validate!(params)
      missing = (CARD_FIELDS + HOLDER_FIELDS).select { |f| params[f].blank? }
      raise Invalid, "Preencha todos os dados do cartão e do titular." if missing.any?
      raise Invalid, "CPF/CNPJ do titular inválido." unless DocumentNumber.valid?(params[:holder_document])
      raise Invalid, "Assinatura não encontrada." if @subscription.nil?
      raise Invalid, "Conta em cortesia: não há cobrança." if @subscription.status == "courtesy"
      raise Invalid, "Defina o preço do plano antes." if price.blank?
    end

    def credit_card(params)
      year = params[:expiry_year].to_s.strip
      year = "20#{year}" if year.size == 2
      { holderName: params[:holder_name].to_s.strip, number: params[:number].to_s.gsub(/\D/, ""),
        expiryMonth: params[:expiry_month].to_s.strip.rjust(2, "0"), expiryYear: year, ccv: params[:ccv].to_s.strip }
    end

    def holder_info(params)
      { name: params[:holder_name].to_s.strip, email: @user.email, cpfCnpj: DocumentNumber.digits(params[:holder_document]),
        postalCode: params[:postal_code].to_s.gsub(/\D/, ""), addressNumber: params[:address_number].to_s.strip,
        phone: params[:phone].to_s.gsub(/\D/, "") }
    end

    def ensure_customer!(holder)
      return if @subscription.provider_customer_id.present?

      customer = @client.create_customer(
        name: @company.name, cpfCnpj: @company.document.presence || holder[:cpfCnpj], email: (@company.owner || @user).email,
        mobilePhone: @company.phone.presence || holder[:phone], externalReference: @company.id, notificationDisabled: false
      )
      @subscription.update!(provider: "asaas", provider_customer_id: customer["id"])
    end

    # Bandeira pelo início do número (Elo e Hipercard antes de Visa/Master, que têm prefixos em comum).
    def brand(number)
      case number
      when /\A(4011|4312|4389|4514|4576|5041|5066|5067|509|6277|6362|6363|650|6516|6550)/ then "ELO"
      when /\A(606282|3841)/ then "HIPERCARD"
      when /\A3[47]/ then "AMEX"
      when /\A4/ then "VISA"
      when /\A(5[1-5]|2[2-7])/ then "MASTERCARD"
      when /\A(6011|65)/ then "DISCOVER"
      end
    end

    def price = @subscription.price.presence || @subscription.plan&.price_for(@subscription.cycle)

    # Fim do teste (ou hoje, se já acabou), no fuso de São Paulo.
    def first_due_date
      today = Time.current.in_time_zone("America/Sao_Paulo").to_date
      trial_end = @subscription.trial_ends_at&.in_time_zone("America/Sao_Paulo")&.to_date
      [ trial_end, today ].compact.max
    end
  end
end
