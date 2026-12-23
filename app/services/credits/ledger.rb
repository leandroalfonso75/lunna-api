# Créditos para imagens com IA (22/12/2026, decisões do dono):
# - cada imagem gerada pela IA gasta 1 crédito, inclusive as reprovadas pela conferência e as refeitas; só a falha
#   técnica (a IA não devolveu imagem) devolve o crédito;
# - cada entrada (compra, assinatura, teste, cortesia) é um lote que vence em N meses (Painel do Lunna, padrão 12);
#   o uso gasta primeiro o lote que vence antes; o que vence sem uso sai no extrato como "vencimento";
# - empresa com "Imagens sem cobrança de créditos" (companies.images_free, as cortesias) não gasta nada; o custo da
#   OpenRouter continua registrado como sempre.
# Tudo sob o lock da empresa, para duas gerações ao mesmo tempo nunca gastarem o mesmo crédito.
module Credits
  module Ledger
    module_function

    def free?(company) = company.images_free

    def balance(company, now = Time.current) = company.credit_lots.usable(now).sum(:remaining)

    # Gasta 1 crédito antes de pedir uma imagem à IA. => a linha do extrato (nil se a empresa não paga por imagens).
    # Sem saldo: Credits::Insufficient.
    def hold!(company, description:, ref: nil, user: nil)
      return nil if free?(company)

      company.with_lock do
        lot = company.credit_lots.usable.order(:expires_at, :created_at).lock.first
        raise Insufficient unless lot

        lot.update!(remaining: lot.remaining - 1)
        company.credit_entries.create!(kind: "uso", credits: -1, lots: [ { "id" => lot.id, "qty" => 1 } ], description: description,
                                       ref_type: ref&.class&.name, ref_id: ref&.id&.to_s, user: user)
      end
    end

    # Falha técnica (a IA não devolveu imagem): o crédito volta para o mesmo lote.
    def refund!(entry, reason: "falha técnica da IA")
      return unless entry
      return if CreditEntry.exists?(refund_of_id: entry.id)

      entry.company.with_lock do
        entry.lots.each { |l| CreditLot.where(id: l["id"]).update_all([ "remaining = remaining + ?", l["qty"].to_i ]) }
        entry.company.credit_entries.create!(kind: "devolucao", credits: -entry.credits, lots: entry.lots, refund_of_id: entry.id,
                                             description: "Devolvido: #{reason}", ref_type: entry.ref_type, ref_id: entry.ref_id)
      end
    end

    # Gasta 1 crédito em volta da chamada que gera a imagem; se ela levantar erro, devolve e repassa o erro.
    def charge(company, description:, ref: nil, user: nil)
      entry = hold!(company, description: description, ref: ref, user: user)
      begin
        yield
      rescue StandardError
        refund!(entry)
        raise
      end
    end

    # Entrada de créditos (um lote). reference: chave para não entrar duas vezes (ex.: pagamento do Asaas).
    def grant!(company, credits, source:, description:, reference: nil, purchase: nil, user: nil, note: nil)
      credits = credits.to_i
      return nil unless credits.positive?
      return nil if reference && company.credit_lots.exists?(reference: reference)

      months = PlatformSetting.current.credit_validity_months
      company.with_lock do
        lot = company.credit_lots.create!(source: source, credits: credits, remaining: credits, expires_at: months.months.from_now,
                                          reference: reference, credit_purchase: purchase, created_by: user, note: note)
        company.credit_entries.create!(kind: "entrada", credits: credits, lots: [ { "id" => lot.id, "qty" => credits } ],
                                       description: description, ref_type: "CreditLot", ref_id: lot.id, user: user)
        lot
      end
    rescue ActiveRecord::RecordNotUnique
      nil
    end

    # Lotes vencidos com sobra: zera e registra no extrato (Credits::ExpireJob, todo dia).
    def expire!(now = Time.current)
      CreditLot.where("remaining > 0").where(expires_at: ..now).find_each do |lot|
        lot.company.with_lock do
          lot.reload
          next unless lot.remaining.positive?

          qty = lot.remaining
          lot.update!(remaining: 0)
          lot.company.credit_entries.create!(kind: "vencimento", credits: -qty, lots: [ { "id" => lot.id, "qty" => qty } ],
                                             description: "Venceram #{qty} #{qty == 1 ? 'crédito' : 'créditos'} (#{SOURCE_LABELS[lot.source]} de #{lot.created_at.in_time_zone('America/Sao_Paulo').strftime('%d/%m/%Y')})")
        end
      end
    end

    SOURCE_LABELS = { "compra" => "compra", "assinatura" => "assinatura", "teste" => "teste grátis", "cortesia" => "cortesia" }.freeze

    # Resumo para a tela: saldo, se é sem cobrança e os próximos vencimentos.
    def summary(company)
      lots = company.credit_lots.usable.order(:expires_at).to_a
      { balance: lots.sum(&:remaining), free: free?(company),
        expiring: lots.group_by { |l| l.expires_at.in_time_zone("America/Sao_Paulo").to_date }.first(3)
                      .map { |date, list| { date: date.iso8601, credits: list.sum(&:remaining) } } }
    end
  end
end
