# Implantação no plano mensal (23/12/2026): cobrança avulsa lançada pelo administrador do Lunna no Painel, no valor da
# implantação do plano (no anual ela é inclusa). O cliente paga pelo link do Asaas (Pix, boleto ou cartão); o aviso do
# Asaas atualiza a situação (implementation_status).
module Billing
  class ImplementationCharge
    class Error < StandardError; end

    def initialize(company, client: Asaas::Client.new)
      @company = company
      @client = client
    end

    def call
      sub = @company.subscription or raise Error, "A empresa não tem assinatura."
      raise Error, "No plano anual a implantação é inclusa." if sub.cycle == "annual"
      raise Error, "A implantação já foi cobrada." if sub.implementation_payment_id.present? && sub.implementation_status != "DELETED"
      raise Error, "O pagamento pelo Asaas ainda não está configurado no Lunna." unless Asaas::Client.configured?

      fee = sub.plan&.implementation_fee.to_f
      raise Error, "O plano não tem valor de implantação." unless fee >= Plan::MIN_PRICE

      customer = Credits::Purchase.new(@company, client: @client).send(:customer_id, nil)
      due = (Time.current.in_time_zone("America/Sao_Paulo").to_date + 3).iso8601
      payment = @client.create_payment(customer: customer, billingType: "UNDEFINED", value: fee, dueDate: due,
                                       description: "Lunna: implantação do plano #{sub.plan.name}", externalReference: "implantacao:#{@company.id}")
      sub.update!(implementation_payment_id: payment["id"], implementation_invoice_url: payment["invoiceUrl"], implementation_status: payment["status"])
      sub
    rescue Asaas::Error, Credits::Purchase::Error => e
      raise Error, e.message
    end
  end
end
