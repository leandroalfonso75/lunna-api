# Compra de um pacote de créditos para imagens com IA pelo Asaas (22/12/2026).
#   Pix: cria a cobrança e devolve o QR Code e o "copia e cola" para a tela;
#   cartão: cria a cobrança e devolve o link da página de pagamento do Asaas (o cartão é digitado lá, nunca no Lunna).
# Os créditos entram quando o Asaas confirma o pagamento: pelo aviso (webhook) ou pela releitura (refresh!).
module Credits
  class Purchase
    class Error < StandardError; end

    PAID = Billing::ApplyPayment::PAID
    REVERSED = Billing::ApplyPayment::REVERSED

    def self.packages = Array(PlatformSetting.current.credit_packages).map { |p| { credits: p["credits"].to_i, price: p["price"].to_f } }

    def initialize(company, user: nil, client: Asaas::Client.new)
      @company = company
      @user = user
      @client = client
    end

    def create(credits:, billing_type:, document: nil)
      package = self.class.packages.find { |p| p[:credits] == credits.to_i } or raise Error, "Escolha um dos pacotes."
      billing_type = billing_type.to_s.upcase
      raise Error, "Escolha Pix ou cartão." unless CreditPurchase::BILLING_TYPES.include?(billing_type)
      raise Error, "O pagamento pelo Asaas ainda não está configurado no Lunna." unless Asaas::Client.configured?

      customer = customer_id(document)
      today = Time.current.in_time_zone("America/Sao_Paulo").to_date
      payment = @client.create_payment(
        customer: customer, billingType: billing_type, value: package[:price], dueDate: (today + 1).iso8601,
        description: "Lunna: #{package[:credits]} créditos para imagens com IA", externalReference: "credits:#{@company.id}"
      )
      purchase = @company.credit_purchases.create!(user: @user, credits: package[:credits], amount: package[:price], billing_type: billing_type,
                                                   provider_payment_id: payment["id"], invoice_url: payment["invoiceUrl"],
                                                   due_date: payment["dueDate"], last_status: payment["status"])
      load_pix(purchase, tries: 3) if billing_type == "PIX"
      purchase
    rescue Asaas::Error => e
      raise Error, e.message
    end

    # Relê a cobrança no Asaas (botão "Já paguei" e conferência): aplica se mudou.
    def refresh!(purchase)
      load_pix(purchase) if purchase.billing_type == "PIX" && purchase.pix_payload.blank? && purchase.status == "pendente"
      self.class.apply(purchase, @client.payment(purchase.provider_payment_id))
    rescue Asaas::Error => e
      raise Error, e.message
    end

    # Aplica uma cobrança do Asaas à compra: paga → os créditos entram (uma vez); estornada → tira o que sobrou do lote.
    def self.apply(purchase, payment)
      status = payment["status"].to_s
      purchase.update!(last_status: status)
      if PAID.include?(status) && purchase.status == "pendente"
        purchase.update!(status: "paga", paid_at: Time.current)
        Ledger.grant!(purchase.company, purchase.credits, source: "compra", purchase: purchase, user: purchase.user,
                                                          reference: "asaas:#{purchase.provider_payment_id}",
                                                          description: "Compra de #{purchase.credits} créditos (#{purchase.billing_type == 'PIX' ? 'Pix' : 'cartão'})")
      elsif REVERSED.include?(status) && purchase.status == "paga"
        reverse!(purchase)
      elsif %w[DELETED OVERDUE].include?(status) && purchase.status == "pendente"
        purchase.update!(status: "cancelada")
      end
      purchase
    end

    def self.reverse!(purchase)
      purchase.update!(status: "estornada")
      lot = purchase.credit_lot or return
      purchase.company.with_lock do
        lot.reload
        qty = lot.remaining
        next unless qty.positive?

        lot.update!(remaining: 0)
        purchase.company.credit_entries.create!(kind: "vencimento", credits: -qty, lots: [ { "id" => lot.id, "qty" => qty } ],
                                                description: "Pagamento estornado: saíram os #{qty} créditos que sobravam da compra")
      end
    end

    private

    # O QR Code do Pix às vezes ainda não está pronto logo depois de criar a cobrança (visto no sandbox em 22/12/2026):
    # tenta de novo; se não vier, a compra fica sem ele e a tela pede de novo ("Atualizar").
    def load_pix(purchase, tries: 1)
      tries.times do |i|
        pix = @client.pix_qr_code(purchase.provider_payment_id)
        return purchase.update!(pix_payload: pix["payload"], pix_image: pix["encodedImage"], pix_expires_at: pix["expirationDate"])
      rescue Asaas::Error
        sleep(1.5) if i < tries - 1
      end
      nil
    end

    # Cliente do Asaas da empresa: o da assinatura, ou um novo (com o CPF/CNPJ da empresa ou o informado na compra).
    def customer_id(document)
      sub = @company.subscription
      return sub.provider_customer_id if sub&.provider_customer_id.present?

      doc = @company.document.presence || DocumentNumber.digits(document).presence
      raise Error, "Informe o CPF ou CNPJ de quem paga." if doc.blank?

      customer = @client.create_customer(name: @company.name, cpfCnpj: doc, email: (@company.owner || @user)&.email,
                                         mobilePhone: @company.phone.presence, externalReference: @company.id, notificationDisabled: false)
      sub&.update!(provider_customer_id: customer["id"])
      customer["id"]
    end
  end
end
