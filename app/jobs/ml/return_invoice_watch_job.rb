# Nota de devolução automática (pedido do usuário em 22/12/2026): ao clicar em "emitir nota" (Reclamações › Devoluções ›
# Sem nota de devolução), o Lunna confere a nota dessa devolução 1, 3, 5 e 10 minutos depois, pela API oficial (só leitura:
# a nota "Devolução de mercadorias" do envio no ML, ou a nota de entrada no Olist). Achada, a devolução sai da guia sozinha,
# sem o botão "Ok, nota de retorno emitida". Depois disso, a leitura de 5 em 5 minutos confere de novo a cada 30 minutos.
module Ml
  class ReturnInvoiceWatchJob < ApplicationJob
    queue_as :claims

    WAITS = [ 1.minute, 3.minutes, 5.minutes, 10.minutes ].freeze
    # "Conferindo…" na tela enquanto houver conferência marcada (a última sai 10 min depois do clique)
    WINDOW = 11.minutes

    def self.start(account, claim)
      claim.update_columns(return_invoice_watch_at: Time.current)
      WAITS.each { |wait| set(wait: wait).perform_later(account.id, claim.id) }
    end

    def self.check_now(account, claim)
      return claim if claim.return_invoice.present?

      Ml::OAuth.refresh!(account)
      client = Ml::Client.new(access_token: account.reload.access_token)
      Ml::Sync::ReturnInvoices.call(client, account, only: [ claim.id ], force: true)
      claim.reload
    rescue Ml::Client::Error, Ml::OAuth::Error => e
      Rails.logger.warn("[nota de devolução] reclamação #{claim.claim_id}: #{e.message}")
      claim
    end

    def perform(account_id, claim_id)
      account = MlAccount.find_by(id: account_id)
      claim = account&.ml_claims&.find_by(id: claim_id)
      self.class.check_now(account, claim) if claim
    end
  end
end
