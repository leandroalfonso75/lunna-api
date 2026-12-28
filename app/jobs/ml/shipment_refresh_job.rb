# Relê na hora o envio no ML depois de uma ação do Lunna (DC-e, etiqueta, nota no ERP), para a venda mudar de aba sem
# esperar a rodada de sincronização (28/12/2026: depois da DC-e a venda levava ~1 min, às vezes mais, para sair de
# Aprovado; o ML gera a DC-e e o CT-e em ~10 s). Enquanto algum envio ainda estiver num dos substatus de wait_while
# (ex.: invoice_pending, o ML ainda gerando o CT-e), lê de novo a cada WAIT, até MAX_ATTEMPTS (~2 min).
module Ml
  class ShipmentRefreshJob < ApplicationJob
    queue_as :default
    queue_with_priority(-10) # na frente da sincronização (Solid Queue: número menor vem antes)

    WAIT = 5.seconds
    MAX_ATTEMPTS = 24

    def perform(account_id, shipping_ids, wait_while: [], attempt: 0)
      account = MlAccount.active.find_by(id: account_id)
      return unless account

      Ml::OAuth.refresh!(account)
      client = Ml::Client.new(access_token: account.access_token)
      pending = Array(shipping_ids).uniq.select do |sid|
        shipment = Ml::Sync::Shipments.build(client, sid)
        account.ml_orders.where(shipping_id: sid).update_all(shipment: shipment, shipment_synced_at: Time.current)
        Array(wait_while).include?(shipment["substatus"])
      rescue Ml::Client::Error => e
        Rails.logger.warn("Ml::ShipmentRefreshJob #{sid}: #{e.message}")
        false
      end
      return if pending.empty? || attempt + 1 >= MAX_ATTEMPTS

      self.class.set(wait: WAIT).perform_later(account.id, pending, wait_while: wait_while, attempt: attempt + 1)
    rescue Ml::OAuth::Error => e
      Rails.logger.warn("Ml::ShipmentRefreshJob: #{e.message}")
    end
  end
end
