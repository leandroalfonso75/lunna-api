# Orquestra uma rodada de sincronização (SPEC 4, DECISOES §6): resolve qual
# rodada usar (ou se já tem uma em andamento), roda as etapas em ordem e
# fecha o registro em ml_sync_runs. Só a falha da etapa 0 (renovar token)
# encerra a rodada com ok: false; as demais falhas viram nota e a rodada
# segue com ok: true.
module Ml
  module Sync
    class Run
      STALE_AFTER = 6.minutes
      VISITS_EVERY = 30.minutes
      QUALITY_EVERY = 6.hours
      DETAILS_EVERY = 12.hours
      QUALITY_BATCH = 200
      DETAILS_BATCH = 60
      SHIPMENTS_BATCH = 60
      BILLING_BATCH = 150
      CLAIMS_BATCH = 40
      ADS_EVERY = 3.hours
      ADS_RECENT_EVERY = 30.minutes
      PROMOTIONS_EVERY = 1.hour
      CATALOG_EVERY = 30.minutes
      DETAIL_MAX_LENGTH = 2_000

      # `sleeper:` só existe pra não dormir de verdade nos specs quando uma
      # etapa bate num 429/5xx (retentativa do Ml::Client) — em produção usa
      # o `sleep` real, igual ao default do próprio Client.
      def self.call(account, run_id: nil, sleeper: ->(seconds) { sleep(seconds) })
        new(account, run_id, sleeper).call
      end

      def initialize(account, run_id, sleeper)
        @account = account
        @run_id = run_id
        @sleeper = sleeper
        @notes = []
      end

      def call
        run = resolve_run!
        return unless run

        begin
          Ml::OAuth.refresh!(@account)
        rescue Ml::OAuth::Error
          run.update!(finished_at: Time.current, ok: false, detail: truncate(@account.last_error))
          return
        end

        client = Ml::Client.new(access_token: @account.access_token, sleeper: @sleeper)
        # apelido do perfil no ML (o nome da conta no Lunna acompanha a mudança feita no ML)
        step(:perfil) { Ml::Sync::Profile.call(client, @account) }

        scan_result = Ml::Sync::Scan.call(client, @account.seller_id)
        @notes.concat(scan_result.notes)

        items_result = Ml::Sync::Items.call(client, @account, scan_result.ids)
        @notes.concat(items_result.notes)

        # Promoções logo depois dos anúncios: a conferência de hora em hora só age com elas lidas há menos de 90 min.
        # Cada etapa isolada (02/12/2026: uma falha de conexão no meio derrubava a rodada antes de ler as promoções).
        step(:promocoes) { sync_promotions(client) }
        step(:full) { sync_full_stock(client) }
        step(:envios_full) { @notes.concat(Ml::Sync::FullInbounds.call(client, @account).notes) }
        step(:visitas) { sync_visits(client) }
        orders_result = step(:pedidos) { sync_orders(client) }
        step(:envios) { sync_shipments(client) }
        step(:faturamento) { sync_billing(client) }
        step(:rebate_tarifa) { sync_fee_rebates(client) }
        step(:reclamacoes) { sync_claims(client) }
        step(:central_reclamacoes) { sync_claims_center(client) }
        step(:perguntas) { sync_questions(client) }
        step(:mensagens) { sync_messages(client) }
        step(:cobrancas) { sync_billing_charges(client) }
        step(:mercado_pago) { sync_mercado_pago }
        step(:ads) { sync_ads(client) }
        step(:catalogo) { sync_catalog(client) }
        step(:qualidade) { sync_quality(client) }
        step(:detalhes) { sync_details(client) }

        Painel::ItemMetrics.refresh(@account)

        run.update!(
          finished_at: Time.current,
          ok: true,
          items: items_result.ids.size,
          orders: orders_result&.order_ids&.size.to_i,
          detail: truncate(@notes.join("\n"))
        )
      rescue StandardError => e
        # Erro inesperado (não é falha de API tratada como nota): fecha a rodada
        # como falha na hora, em vez de deixá-la aberta até virar "interrompida".
        run&.update_columns(finished_at: Time.current, ok: false,
          detail: truncate((@notes + [ "Erro inesperado na sincronização (#{e.class})." ]).join("\n")))
        raise
      end

      private

      # Fecha rodadas presas (>= 6 min sem terminar) antes de decidir se essa
      # execução pode seguir. Se ainda sobrar uma rodada em andamento que não
      # seja a que essa execução recebeu, não faz nada ("rodada anterior
      # ainda em andamento").
      def resolve_run!
        MlSyncRun.unfinished.where(ml_account: @account).where("started_at <= ?", STALE_AFTER.ago)
          .update_all(finished_at: Time.current, ok: false, detail: "interrompida")

        blocking = MlSyncRun.unfinished.where(ml_account: @account)
        blocking = blocking.where.not(id: @run_id) if @run_id
        return nil if blocking.exists?

        @run_id ? MlSyncRun.find(@run_id) : MlSyncRun.create!(ml_account: @account, started_at: Time.current)
      end

      # Estoque do Full direto do ML, a cada rodada (5 min).
      def sync_full_stock(client)
        result = Ml::Sync::FullStock.call(client, @account)
        @notes.concat(result.notes)
      end

      def sync_visits(client)
        return if @account.visits_synced_at.present? && @account.visits_synced_at > VISITS_EVERY.ago

        ids = @account.ml_items.where(status: %w[active paused]).pluck(:item_id)
        result = Ml::Sync::Visits.call(client, @account, ids)
        @notes.concat(result.notes)
        @account.update_columns(visits_synced_at: Time.current)
      end

      def sync_orders(client)
        backfilling = @account.orders_backfilled_at.nil?
        from = backfilling ? 95.days.ago.beginning_of_day : 4.days.ago.beginning_of_day

        result = Ml::Sync::Orders.call(client, @account, from: from)
        @notes.concat(result.notes)
        unless backfilling
          # vendas antigas alteradas (cancelamento, reclamação, devolução) também são relidas
          updated = Ml::Sync::Orders.call(client, @account, from: 2.days.ago, field: :updated)
          @notes.concat(updated.notes)
        end
        @account.update_columns(orders_backfilled_at: Time.current) if backfilling && result.ok

        result
      end

      # Publicidade (seção Ads): leitura completa a cada 3 horas e, entre elas, ontem e hoje a cada 30 minutos.
      def sync_ads(client)
        full_due = @account.ads_synced_at.nil? || @account.ads_synced_at <= ADS_EVERY.ago
        recent_due = @account.ads_recent_synced_at.nil? || @account.ads_recent_synced_at <= ADS_RECENT_EVERY.ago
        return unless full_due || recent_due

        result = full_due ? Ml::Sync::Ads.call(client, @account) : Ml::Sync::Ads.refresh_recent(client, @account)
        @notes.concat(result.notes)
      end

      # Envio dos pedidos recentes (seção Vendas), 60 por rodada.
      def sync_shipments(client)
        result = Ml::Sync::Shipments.call(client, @account, limit: SHIPMENTS_BATCH, since: 95.days.ago)
        @notes.concat(result.notes)
      end

      # Central de Promoções (seção Promoções): promoções da conta e ofertas de cada anúncio, a cada hora.
      def sync_promotions(client)
        return if @account.promotions_synced_at.present? && @account.promotions_synced_at > PROMOTIONS_EVERY.ago

        result = Ml::Sync::Promotions.call(client, @account)
        @notes.concat(result.notes)
      end

      # Catálogo (seção Promoções): ganhando ou perdendo e o preço para ganhar, a cada 30 minutos.
      def sync_catalog(client)
        last = @account.ml_items.where(status: "active", catalog_listing: true).minimum(:catalog_checked_at)
        return if last.present? && last > CATALOG_EVERY.ago

        @notes.concat(Ml::Sync::CatalogStatus.call(client, @account).notes)
      end

      # Nome, CPF/CNPJ e cidade/UF do comprador (coluna "Cliente" de Vendas), 150 pedidos por rodada (mais novos primeiro).
      def sync_billing(client)
        result = Ml::Sync::BillingInfo.call(client, @account, limit: BILLING_BATCH, since: 95.days.ago)
        @notes.concat(result.notes)
      end

      # Rebate da tarifa das vendas (card "Ganhos com Rebate" de Vendas), um lote de 50 por rodada (mais novas primeiro).
      def sync_fee_rebates(client)
        result = Ml::Sync::SaleFeeRebates.call(client, @account, since: 95.days.ago)
        @notes.concat(result.notes)
      end

      # Extrato de faturamento (card Devoluções em Reclamações): período aberto e o anterior, uma vez por dia.
      def sync_billing_charges(client)
        return unless Ml::Sync::BillingCharges.due?(@account)

        @notes.concat(Ml::Sync::BillingCharges.call(client, @account, sleeper: @sleeper).notes)
      end

      # Aba Repasses (Financeiro): pagamentos e relatório de liberações do Mercado Pago, com o mesmo token do ML.
      def sync_mercado_pago
        mp = Mp::Client.new(access_token: @account.access_token, sleeper: @sleeper)
        @notes.concat(Mp::Sync::Payments.call(mp, @account).notes)
        @notes.concat(Mp::Sync::ReleaseReports.call(mp, @account).notes)
      rescue StandardError => e # o Mercado Pago é complementar: uma falha aqui não derruba a rodada do ML
        @notes << "Mercado Pago: #{e.message.truncate(160)}"
      end

      # Seção Reclamações: lista de todas as reclamações e os detalhes de 30 por rodada (Ml::Sync::ClaimsCenter).
      def sync_claims_center(client)
        @notes.concat(Ml::Sync::ClaimsCenter.call(client, @account).notes)
        # nota fiscal de devolução das devoluções efetivadas (ML no Full, Olist nas demais); falha aqui não derruba a rodada
        begin
          @notes.concat(Ml::Sync::ReturnInvoices.call(client, @account).notes)
        rescue StandardError => e
          @notes << "Notas de devolução: #{e.message.truncate(160)}"
        end
      end

      # Seção Perguntas: as sem resposta e as mais recentes (todas 1x por dia).
      def sync_questions(client)
        @notes.concat(Ml::Sync::Questions.call(client, @account).notes)
      end

      # Seção Mensagens: conversas de pós-venda (não lidas, abertas recentes e vendas ainda não conferidas).
      def sync_messages(client)
        @notes.concat(Ml::Sync::Messages.call(client, @account).notes)
      end

      # Reclamações, cancelamentos por mediação e devoluções das vendas (motivo, resultado, devolução).
      def sync_claims(client)
        result = Ml::Sync::Claims.call(client, @account, limit: CLAIMS_BATCH, since: 95.days.ago)
        @notes.concat(result.notes)
      end

      # Anúncios de catálogo ficam de fora: /item/{id}/performance responde 400
      # "Product items are not supported" para todos eles (sem nota = "não calculou").
      def sync_quality(client)
        ids = @account.ml_items.where(status: "active", catalog_listing: [ false, nil ])
          .where("quality_checked_at IS NULL OR quality_checked_at <= ?", QUALITY_EVERY.ago)
          .order(Arel.sql("quality_checked_at ASC NULLS FIRST"))
          .limit(QUALITY_BATCH)
          .pluck(:item_id)

        result = Ml::Sync::Quality.call(client, ids)
        @notes.concat(result.notes)
      end

      def sync_details(client)
        items = @account.ml_items.where(status: %w[active paused under_review])
          .where("details_checked_at IS NULL OR details_checked_at <= ?", DETAILS_EVERY.ago)
          .order(Arel.sql("details_checked_at ASC NULLS FIRST"))
          .limit(DETAILS_BATCH)

        result = Ml::Sync::Details.call(client, @account, items)
        @notes.concat(result.notes)
      end

      # roda uma etapa; erro inesperado nela vira nota e a rodada segue (o token renovado vale para todas)
      def step(name)
        yield
      rescue Ml::OAuth::Error
        raise
      rescue StandardError => e
        Rails.logger.warn("[sync] etapa #{name} falhou: #{e.class}: #{e.message}")
        @notes << "etapa #{name} falhou (#{e.class}: #{e.message.to_s.first(120)}); as outras seguiram"
        nil
      end

      def truncate(text)
        text.to_s[0, DETAIL_MAX_LENGTH]
      end
    end
  end
end
