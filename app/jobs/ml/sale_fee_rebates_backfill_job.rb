# Lê o rebate da tarifa das vendas já importadas (Ml::Sync::SaleFeeRebates), em lotes de 50 com pausa entre eles e espera quando bate no limite (limite
# de taxa do faturamento do ML). Roda em pedaços e se reagenda enquanto houver vendas a ler. A sincronização normal lê as
# vendas novas, um lote por rodada.
module Ml
  class SaleFeeRebatesBackfillJob < ApplicationJob
    queue_as :default

    BATCHES_PER_RUN = 20
    # Token recusado (401) no meio da rodada: tenta de novo com o token renovado, até AUTH_RETRIES vezes seguidas.
    AUTH_RETRIES = 3
    AUTH_RETRY_WAIT = 1.minute

    def perform(account_id, since: nil, auth_retries: 0)
      account = MlAccount.active.find_by(id: account_id)
      return unless account

      from = since && Time.zone.parse(since)
      # Renova o token antes de cada lote (refresh! só chama o ML perto de vencer): uma rodada pode durar mais que o
      # que resta do token (27/12/2026: a carga parou com "token inválido" no meio de uma rodada).
      renew = lambda do
        Ml::OAuth.refresh!(account)
        Ml::Client.new(access_token: account.access_token)
      end
      result = Ml::Sync::SaleFeeRebates.call(renew.call, account, batches: BATCHES_PER_RUN, since: from, renew: renew)
      Rails.logger.info("Ml::SaleFeeRebatesBackfillJob #{account.nickname}: #{result.count} lidas, faltam #{result.remaining} #{result.notes.join('; ')}")
      return retry_unauthorized(account, since, auth_retries) if result.unauthorized
      return if result.notes.any? || result.count.zero? || Ml::Sync::SaleFeeRebates.due(account, since: from).none?

      self.class.perform_later(account.id, since: since)
    rescue Ml::OAuth::Error => e
      Rails.logger.warn("Ml::SaleFeeRebatesBackfillJob: #{e.message}")
    end

    private

    # O ML recusou um token que ainda constava válido: marca como vencido para a próxima rodada renovar de fato.
    def retry_unauthorized(account, since, auth_retries)
      return if auth_retries >= AUTH_RETRIES

      account.update_columns(expires_at: Time.current)
      self.class.set(wait: AUTH_RETRY_WAIT).perform_later(account.id, since: since, auth_retries: auth_retries + 1)
    end
  end
end
