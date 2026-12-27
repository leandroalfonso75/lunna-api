# Lê o rebate da tarifa das vendas já importadas (Ml::Sync::SaleFeeRebates), em lotes de 50 com pausa entre eles e espera quando bate no limite (limite
# de taxa do faturamento do ML). Roda em pedaços e se reagenda enquanto houver vendas a ler. A sincronização normal lê as
# vendas novas, um lote por rodada.
module Ml
  class SaleFeeRebatesBackfillJob < ApplicationJob
    queue_as :default

    BATCHES_PER_RUN = 20

    def perform(account_id, since: nil)
      account = MlAccount.active.find_by(id: account_id)
      return unless account

      Ml::OAuth.refresh!(account)
      client = Ml::Client.new(access_token: account.access_token)
      from = since && Time.zone.parse(since)
      result = Ml::Sync::SaleFeeRebates.call(client, account, batches: BATCHES_PER_RUN, since: from)
      Rails.logger.info("Ml::SaleFeeRebatesBackfillJob #{account.nickname}: #{result.count} lidas, faltam #{result.remaining} #{result.notes.join('; ')}")
      return if result.notes.any? || result.count.zero? || Ml::Sync::SaleFeeRebates.due(account, since: from).none?

      self.class.perform_later(account.id, since: since)
    rescue Ml::OAuth::Error => e
      Rails.logger.warn("Ml::SaleFeeRebatesBackfillJob: #{e.message}")
    end
  end
end
