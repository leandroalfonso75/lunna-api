# Limite de gerações de texto por IA por mês (23/12/2026, decisão do dono): vem do plano da assinatura (no teste, o
# limite do teste do plano). Aviso a partir de 80% e bloqueio em 100%, com contador visível; conta de cortesia não tem
# limite. Conta como geração cada chamada de texto da IA única do Lunna (AiUsage: respostas, mensagens, contestações,
# títulos, ficha, descrição, palavras-chave, plano de ação) e os títulos e fichas do Criar Produto com IA; a conferência
# da capa e tudo o que é das imagens fica de fora (as imagens têm os créditos).
module Ai
  module TextQuota
    class Exceeded < Ai::Platform::Unavailable
      def initialize(msg = "O limite de gerações de texto por IA do seu plano neste mês acabou. Ele volta no dia 1º, ou fale com o Lunna para mudar de plano.") = super
    end

    WARN_AT = 0.8
    IMAGE_FEATURES = %w[checagem_capa].freeze
    CATALOG_TEXT = %w[titulo ficha].freeze

    module_function

    def month_start(now = Time.current) = now.in_time_zone("America/Sao_Paulo").beginning_of_month

    # nil = sem limite
    def limit(company)
      sub = company.subscription
      return nil if sub.nil? || sub.status == "courtesy" || sub.plan.nil?

      sub.status == "trialing" ? sub.plan.trial_text_limit : sub.plan.text_limit
    end

    def used(company, now = Time.current)
      since = month_start(now)
      AiUsage.where(company_id: company.id, created_at: since..).where.not(feature: IMAGE_FEATURES).count +
        CatalogImageGeneration.where(company_id: company.id, created_at: since.., purpose: CATALOG_TEXT).count
    end

    def status(company)
      lim = limit(company)
      n = used(company)
      return { used: n, limit: nil, unlimited: true, warn: false, blocked: false } if lim.nil?

      { used: n, limit: lim, unlimited: false, pct: lim.zero? ? 100 : (n * 100.0 / lim).round, warn: n >= (lim * WARN_AT).ceil, blocked: n >= lim,
        resets_on: month_start.next_month.to_date.iso8601 }
    end

    # Antes de cada geração de texto: levanta Exceeded quando o limite do mês acabou.
    def check!(company)
      return if company.nil?

      lim = limit(company)
      raise Exceeded if lim && used(company) >= lim
    end
  end
end
