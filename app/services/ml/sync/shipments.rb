# Envio de cada pedido (/shipments/{id} + /shipments/{id}/costs). Guarda só o que a seção
# Vendas mostra e descarta endereço, telefone e nome do comprador (dados pessoais).
# Envio já entregue/cancelado/devolvido não é relido, a não ser que o pedido mude depois da última leitura
# (cancelamento, reclamação, devolução): aí o envio é relido na próxima rodada.
# Abas por situação (28/12/2026): envio que ainda não saiu (pending, handling, ready_to_ship) de venda recente é relido a
# cada rodada (5 min), para a venda mudar de aba logo depois de emitida a nota/DC-e ou postada; os demais, de 2 em 2 h.
# Para esses envios guarda também o dia em que o ML libera o envio (shipping_option.buffering) e o prazo de postagem
# (GET /shipments/{id}/sla).
module Ml
  module Sync
    module Shipments
      FINAL_STATUSES = %w[delivered cancelled not_delivered returned].freeze
      ACTIVE_STATUSES = %w[pending handling ready_to_ship].freeze
      REFRESH_AFTER = 2.hours
      ACTIVE_REFRESH_AFTER = 4.minutes # a rodada é de 5 em 5 minutos
      ACTIVE_DAYS = 20

      Result = Struct.new(:count, :notes, :remaining, keyword_init: true)

      # Pedidos que precisam de envio (sem envio lido, envio ainda em andamento ou pedido alterado depois da
      # leitura do envio): primeiro os nunca lidos, depois os lidos há mais tempo (o envio que ainda não saiu, relido
      # a cada rodada, não toma a vez dos outros). `limit` quebra o trabalho em rodadas curtas.
      def self.pending(account, since: nil)
        scope = account.ml_orders.where.not(shipping_id: nil)
        scope = scope.where("date_created >= ?", since) if since
        scope.where(
          "shipment IS NULL OR shipment_synced_at IS NULL OR (COALESCE(shipment->>'status', '') NOT IN (?) AND shipment_synced_at <= ?) " \
          "OR (shipment->>'status' IN (?) AND date_created >= ? AND shipment_synced_at <= ?) " \
          "OR (payload->>'last_updated')::timestamptz > shipment_synced_at",
          FINAL_STATUSES, REFRESH_AFTER.ago, ACTIVE_STATUSES, ACTIVE_DAYS.days.ago, ACTIVE_REFRESH_AFTER.ago
        ).order(Arel.sql("shipment_synced_at ASC NULLS FIRST, date_created DESC"))
      end

      # Relê o envio na próxima rodada (ex.: logo depois de emitir a nota, a DC-e ou a etiqueta). Todas as vendas do mesmo
      # envio (carrinho) entram, porque cada uma guarda a sua cópia do envio.
      def self.refresh_soon!(orders)
        ids = Array(orders).map { |o| o.respond_to?(:order_id) ? o.order_id : o }
        shipping_ids = MlOrder.where(order_id: ids).where.not(shipping_id: nil).select(:shipping_id)
        MlOrder.where(shipping_id: shipping_ids).update_all(shipment_synced_at: nil)
      end

      def self.call(client, account, limit:, since: nil)
        notes = []
        done = 0
        scope = pending(account, since: since)
        orders = scope.limit(limit).to_a

        orders.each do |order|
          order.update_columns(shipment: build(client, order.shipping_id), shipment_synced_at: Time.current)
          done += 1
        rescue Ml::Client::NotFound
          # envio apagado/sem acesso: marca como lido para não tentar de novo a cada rodada
          order.update_columns(shipment: { "status" => "unavailable" }, shipment_synced_at: Time.current)
        rescue Ml::Client::Error => e
          notes << "envio #{order.shipping_id}: #{e.message}"
          break if e.status == 401 || e.status == 403
        end

        Result.new(count: done, notes: notes.first(5), remaining: scope.count)
      end

      def self.build(client, shipping_id)
        shipment = client.shipment(shipping_id)
        costs = begin
          client.shipment_costs(shipping_id)
        rescue Ml::Client::Error
          nil
        end
        sla = if ACTIVE_STATUSES.include?(shipment["status"])
          begin
            client.shipment_sla(shipping_id)
          rescue Ml::Client::Error
            nil
          end
        end
        slim(shipment, costs, sla)
      end

      def self.slim(shipment, costs, sla = nil)
        option = shipment["shipping_option"] || {}
        sender = costs && Array(costs["senders"]).first

        {
          "id" => shipment["id"],
          "status" => shipment["status"],
          "substatus" => shipment["substatus"],
          "logistic_type" => shipment["logistic_type"],
          "mode" => shipment["mode"],
          "tracking_number" => shipment["tracking_number"],
          "tracking_method" => shipment["tracking_method"],
          "date_created" => shipment["date_created"],
          "last_updated" => shipment["last_updated"],
          "status_history" => shipment["status_history"],
          "substatus_history" => Array(shipment["substatus_history"]).first(20),
          "base_cost" => shipment["base_cost"],
          "order_cost" => shipment["order_cost"],
          "method_name" => option["name"],
          "delivery_type" => option["delivery_type"],
          "buyer_cost" => option["cost"],
          "list_cost" => option["list_cost"],
          "estimated_delivery" => option.dig("estimated_delivery_final", "date") || option.dig("estimated_delivery_time", "date"),
          "estimated_delivery_limit" => option.dig("estimated_delivery_limit", "date"),
          # dia em que o ML libera o envio (antes disso a venda fica "Em aberto") e prazo para postar
          "release_date" => option.dig("buffering", "date"),
          "post_deadline" => sla && sla["expected_date"],
          "sla_status" => sla && sla["status"],
          "destination_city" => shipment.dig("receiver_address", "city", "name"),
          "destination_state" => shipment.dig("receiver_address", "state", "name"),
          "seller_cost" => sender && sender["cost"],
          "seller_discounts" => sender && sender["discounts"],
          "buyer_paid" => costs&.dig("receiver", "cost"),
          "gross_amount" => costs && costs["gross_amount"]
        }
      end
    end
  end
end
