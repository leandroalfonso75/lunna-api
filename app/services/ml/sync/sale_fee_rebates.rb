# Rebate da tarifa de cada venda (card "Ganhos com Rebate" de Vendas, pedido do dono em 27/12/2026). Em ofertas com
# parte do Mercado Livre, o ML desconta a parte dele da comissão: a tarifa do pedido já vem líquida e o faturamento da
# venda (GET /billing/integration/group/ML/order/details?order_ids=...) traz "sale_fee" => { gross, net, rebate }.
# Lê em lotes de BATCH pedidos (mais novos primeiro). Pedido que o faturamento ainda não traz é tentado de novo depois de
# RETRY_AFTER; passado GIVE_UP_AFTER da venda, fica com rebate 0. A tarifa usada no lucro não muda (continua a líquida).
module Ml
  module Sync
    module SaleFeeRebates
      # unauthorized: o ML recusou o token (401) no meio da leitura; quem chamou decide se tenta de novo.
      Result = Struct.new(:count, :notes, :remaining, :unauthorized, keyword_init: true)
      BATCH = 50
      PAUSE = 15         # segundos entre lotes: o faturamento do ML aceita poucas chamadas por minuto
      LIMIT_WAIT = 60    # o ML devolve o 429 do faturamento como 400 ("...[ML_DETAILS_BY_ORDER][429]"): espera e tenta de novo
      LIMIT_RETRIES = 3
      RETRY_AFTER = 2.hours
      GIVE_UP_AFTER = 10.days

      def self.pending(account, since: nil)
        scope = account.ml_orders.where(fee_rebate_synced_at: nil)
        scope = scope.where("date_created >= ?", since) if since
        scope.order(date_created: :desc)
      end

      # Pedidos que podem ser pedidos agora (os já tentados há pouco esperam RETRY_AFTER).
      def self.due(account, since: nil)
        pending(account, since: since).where("fee_rebate_checked_at IS NULL OR fee_rebate_checked_at <= ?", RETRY_AFTER.ago)
      end

      # batches: quantos lotes nesta chamada; sleeper/pause: espera entre lotes (limite de taxa do faturamento do ML).
      # renew: chamado antes de cada lote, devolve o cliente com o token renovado (uma rodada longa da carga pode
      # passar da validade do token do ML; em 27/12/2026 a carga parou com o token vencido no meio de uma rodada).
      def self.call(client, account, batches: 1, since: nil, sleeper: ->(s) { sleep(s) }, pause: PAUSE, renew: nil)
        notes = []
        done = 0
        batches.times do |i|
          orders = due(account, since: since).limit(BATCH).to_a
          break if orders.empty?

          sleeper.call(pause) if i.positive?
          client = renew.call if renew
          response = fetch(client, orders.map(&:order_id), sleeper, retries: batches > 1 ? LIMIT_RETRIES : 0)
          done += store(account, orders, response)
        end
        Result.new(count: done, notes: notes, remaining: pending(account, since: since).count)
      rescue Ml::Client::Error => e
        notes << "rebate da tarifa: #{e.message.truncate(160)}"
        Result.new(count: done, notes: notes, remaining: pending(account, since: since).count, unauthorized: e.status == 401)
      end

      def self.fetch(client, ids, sleeper, retries:)
        attempt = 0
        begin
          client.order_billing_details(ids)
        rescue Ml::Client::Error => e
          raise unless rate_limited?(e) && (attempt += 1) <= retries

          sleeper.call(LIMIT_WAIT)
          retry
        end
      end

      def self.rate_limited?(error) = error.status == 429 || error.message.include?("[429]")

      def self.store(account, orders, response)
        now = Time.current
        by_order = Array(response["results"]).index_by { |r| r["order_id"].to_i }
        orders.count do |order|
          row = by_order[order.order_id.to_i]
          if row
            fee = row["sale_fee"] || {}
            order.update_columns(sale_fee_gross: fee["gross"], sale_fee_rebate: fee["rebate"].to_f.round(2),
                                 fee_rebate_synced_at: now, fee_rebate_checked_at: now)
            true
          elsif order.date_created && order.date_created <= GIVE_UP_AFTER.ago
            order.update_columns(sale_fee_rebate: 0, fee_rebate_synced_at: now, fee_rebate_checked_at: now)
            false
          else
            order.update_columns(fee_rebate_checked_at: now)
            false
          end
        end
      end
    end
  end
end
