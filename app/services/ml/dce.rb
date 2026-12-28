# DC-e (Declaração de Conteúdo Eletrônica) emitida pelo Lunna, botão "Emitir DC-e" da seção Vendas (28/12/2026, pedido do
# dono; documentação do ML em developers.mercadolivre.com.br/pt_br/importar-nota-fiscal, enviada pelo dono).
#
# Vale para o site MLB, vendedor pessoa física (conta CPF) ou PJ não contribuinte, logística drop_off, xd_drop_off ou
# cross_docking; PJ contribuinte segue com a NF-e. O ML pede o documento quando libera a venda para postar
# (ready_to_ship + invoice_pending, aba Aprovado); emitida a DC-e (e o CT-e, que o ML gera), o envio vai para
# ready_to_print. Sem DC-e em até 3 dias corridos da venda, o ML cancela o pedido.
#
# A DC-e é do envio: as vendas do mesmo carrinho trazem a mesma (conferido em 28/12/2026 na MANUORTIZ, carrinho
# 2000016842902123: os dois pedidos com o mesmo dce_key). Por isso uma emissão por envio, pelo primeiro pedido.
#
# Emitir gera um documento fiscal de verdade e não tem volta. Proteções: só vendas aptas (qualquer não apta recusa o
# pedido todo); índice único por envio enquanto houver emissão em andamento ou emitida; antes do POST, GET /dce/info
# (se o ML já tem a DC-e, só registra); requested_at gravado antes do POST, para uma nova tentativa do job nunca chamar
# o POST de novo. LUNNA_ML_DCE_WRITES=off desliga a emissão no ambiente.
module Ml
  class Dce
    LOGISTICS = %w[drop_off xd_drop_off cross_docking].freeze
    DEADLINE = 3.days
    MAX_CARTS = 50
    POLL_EVERY = 5.seconds # o ML confirma a DC-e em ~10 s (medido em 28/12/2026); antes 20 s
    MAX_CHECKS = 120 # ~10 minutos esperando o ML confirmar
    COVERED = %w[COVERED completed].freeze

    REASONS = {
      "nfe" => "conta sem DC-e (PJ contribuinte: a venda segue com NF-e)",
      "logistic" => "esta logística não usa DC-e",
      "open" => "ainda não é o dia de postar (Em aberto)",
      "invoiced" => "DC-e já emitida",
      "preparing" => "DC-e já emitida",
      "shipped" => "já enviada",
      "delivered" => "já entregue",
      "cancelled" => "venda cancelada",
      "active" => "DC-e já emitida ou em emissão pelo Lunna",
      nil => "sem situação de envio do ML"
    }.freeze

    Result = Struct.new(:ok, :carts, :blocked, keyword_init: true)

    # Motivo para a venda não poder ter a DC-e emitida agora (nil = apta). A mesma regra libera o botão na tela.
    # Aprovado e também Faturado/Declarado enquanto o ML ainda espera o documento (28/12/2026: emitida só a nota no ERP,
    # o envio segue em invoice_pending e a DC-e que falta ainda pode sair). Liberada a etiqueta (ready_to_print), o ML já
    # tem o documento. Se o ML já tiver a DC-e (emitida pelo site), o Lunna só a registra, sem emitir outra.
    def self.block_reason(account, stage, shipment, active)
      return REASONS["nfe"] unless account&.content_declaration?
      return REASONS["active"] if active

      awaiting_document = shipment&.dig("status") == "ready_to_ship" && shipment&.dig("substatus") == "invoice_pending"
      return REASONS.fetch(stage, REASONS[nil]) unless stage == "approved" || (stage == "invoiced" && awaiting_document)
      return REASONS["logistic"] unless LOGISTICS.include?(shipment&.dig("logistic_type"))

      nil
    end

    # Prazo do ML para a DC-e: 3 dias corridos. A documentação diz "da venda", mas em 28/12/2026 a MANUORTIZ tinha vendas
    # de 22/12 ainda ativas sem DC-e: o ML só as liberou para postar em 28/12. Por isso conta da liberação do envio
    # (date_ready_to_ship; antes dela, o dia previsto de liberação) e, sem nenhuma das duas, da venda.
    def self.deadline(order, shipment = order.shipment)
      base = shipment&.dig("status_history", "date_ready_to_ship").presence || shipment&.dig("release_date").presence
      base = (Time.zone.parse(base.to_s) rescue nil) if base
      base ||= order.date_created
      base && base + DEADLINE
    end

    def initialize(accounts, user: nil)
      @accounts = Array(accounts).index_by(&:id)
      @user = user
    end

    # Confere e agenda a emissão de cada envio. => Result (carts: [{ order_ids:, emission: summary }])
    def request(order_ids)
      ids = Array(order_ids).map(&:to_i).uniq.first(MAX_CARTS * 5)
      orders = MlOrder.where(ml_account_id: @accounts.keys, order_id: ids).to_a
      stages = stages_of(orders.map(&:order_id))
      active = MlDceEmission.blocking.where(ml_account_id: @accounts.keys, shipping_id: orders.filter_map(&:shipping_id)).pluck(:shipping_id).to_set

      blocked = (ids - orders.map(&:order_id)).map { |id| { order_id: id, reason: "venda não encontrada nesta conta" } }
      orders.each do |o|
        reason = self.class.block_reason(@accounts[o.ml_account_id], stages[o.order_id], o.shipment, active.include?(o.shipping_id))
        blocked << { order_id: o.order_id, reason: reason } if reason
      end
      return Result.new(ok: false, carts: [], blocked: blocked) if blocked.any? || orders.empty?

      carts = orders.group_by(&:shipping_id).first(MAX_CARTS).map { |shipping_id, list| schedule(shipping_id, list) }
      Result.new(ok: carts.all? { |c| c[:emission] }, carts: carts, blocked: carts.filter_map { |c| c[:blocked] })
    end

    # Situação das emissões das vendas (a tela acompanha até terminar).
    def status(order_ids)
      MlDceEmission.where(ml_account_id: @accounts.keys).for_orders(order_ids).order(:created_at).map(&:summary)
    end

    # Arquivo (pdf/xml) da DC-e ou do CT-e de uma emissão, pelo ML. => [corpo, content-type, nome]
    def file(emission_id, key, format)
      emission = MlDceEmission.where(ml_account_id: @accounts.keys).find(emission_id)
      raise ActiveRecord::RecordNotFound unless emission.files.any? { |f| f[:key] == key.to_s && f[:format] == format.to_s }

      body, type = client_for(emission.ml_account).dce_file(emission.order_id, key, format)
      doc = emission.files.find { |f| f[:key] == key.to_s }[:document]
      [ body, type, "#{doc.downcase}-#{emission.pack_id || emission.order_id}.#{format}" ]
    end

    # Job: emite (uma vez) e consulta até o ML confirmar. => a emissão
    def self.process!(emission)
      return emission unless emission.status == "processando"

      account = emission.ml_account
      client = new([ account ]).send(:client_for, account)
      unless emission.requested_at
        info = info_or_nil(client, emission.order_id)
        return finish!(emission, info) if covered?(info)

        emission.update!(requested_at: Time.current) # antes do POST: o job nunca emite duas vezes
        response = client.dce_emit(emission.order_id)
        emission.update!(coverage_id: response["id"].to_s.presence)
      end

      info = info_or_nil(client, emission.order_id)
      return finish!(emission, info) if covered?(info)
      return fail!(emission, error_of(info)) if failed?(info)

      emission.increment!(:checks)
      emission.update!(ml_status: info&.dig("status") || "pending")
      if emission.checks >= MAX_CHECKS
        fail!(emission, "O Mercado Livre não confirmou a DC-e em 10 minutos. Confira a venda no ML antes de tentar de novo.")
      end
      emission
    rescue Ml::Client::Error => e
      fail!(emission, message_for(e))
    rescue Ml::OAuth::Error => e
      fail!(emission, "Acesso ao Mercado Livre: #{e.message}")
    end

    def self.info_or_nil(client, order_id)
      client.dce_info(order_id)
    rescue Ml::Client::NotFound
      nil # {"coverages":[]}: ainda sem DC-e
    end

    # Emitida: status "COVERED" (o que o ML devolve de verdade, 28/12/2026) ou "completed" (o da documentação), com algum
    # documento e nenhum recusado. O tipo do documento vem "DCE" nas vendas reais e "NFe" no exemplo da documentação.
    def self.covered?(info)
      docs = info.is_a?(Hash) ? Array(info["documents"]) : []
      COVERED.any? { |s| s.casecmp?(info&.dig("status").to_s) } && docs.any? && docs.none? { |d| d["status"] == "rejected" }
    end

    def self.failed?(info)
      info.is_a?(Hash) && (info["status"].to_s.casecmp?("error") || Array(info["documents"]).any? { |d| d["status"] == "rejected" })
    end

    # O campo error vem em todo documento, vazio quando não há erro.
    def self.error_of(info)
      msg = Array(info["documents"]).filter_map { |d| d.dig("error", "message").presence }.first ||
            info["sub_status"].presence || "erro na emissão"
      "O Mercado Livre recusou a DC-e: #{msg}"
    end

    def self.dce_document(documents)
      docs = Array(documents)
      docs.find { |d| d["document_type"].to_s.casecmp?("DCE") } || docs.find { |d| !d["document_type"].to_s.casecmp?("CTE") } || {}
    end

    def self.finish!(emission, info)
      dce = dce_document(info["documents"])
      emission.update!(status: "emitida", ml_status: info["status"], dce_key: dce["dce_key"], error: nil,
                       documents: Array(info["documents"]).map { |d| d.slice("dce_key", "document_type", "status", "files") },
                       emitted_at: Time.current)
      Ml::Sync::Shipments.refresh_soon!(emission.order_ids) # a venda vai para Faturado/Declarado
      # relê o envio já, e de novo a cada 5 s enquanto o ML gera o CT-e (invoice_pending → ready_to_print)
      Ml::ShipmentRefreshJob.perform_later(emission.ml_account_id, [ emission.shipping_id ], wait_while: %w[invoice_pending waiting_for_carrier_authorization])
      emission
    end

    def self.fail!(emission, message)
      emission.update!(status: "erro", error: message.to_s.truncate(500))
      emission
    end

    def self.message_for(error)
      case error
      when Ml::Client::DceWritesBlocked then "Emissão de DC-e desligada neste ambiente (LUNNA_ML_DCE_WRITES=off)."
      else
        case error.status
        when 400 then "O Mercado Livre não aceitou o número da venda (400)."
        when 401, 403 then "O Mercado Livre recusou o acesso da conta (#{error.status}). Reconecte a conta e tente de novo."
        when 404 then "Venda não encontrada no Mercado Livre (404)."
        when nil then "Sem resposta do Mercado Livre agora. Tente de novo em alguns minutos."
        else
          error.status >= 500 ? "Erro fiscal no Mercado Livre (#{error.status}): #{error.message.split('—').last.to_s.strip.truncate(200)}" : error.message.truncate(300)
        end
      end
    end

    private

    def stages_of(ids)
      MlOrder.where(order_id: ids).pluck(:order_id, Arel.sql(Painel::SalesQuery::STAGE_SQL)).to_h
    end

    # Um envio: emissão pelo primeiro pedido do envio; todas as vendas do carrinho ficam na emissão.
    def schedule(shipping_id, list)
      account = @accounts[list.first.ml_account_id]
      all = account.ml_orders.where(shipping_id: shipping_id).where.not(status: %w[cancelled invalid]).order(:order_id).pluck(:order_id)
      all = (all | list.map(&:order_id)).sort
      emission = MlDceEmission.create!(company_id: account.company_id, ml_account: account, user: @user, order_id: all.first,
                                       shipping_id: shipping_id, pack_id: list.first.pack_id, order_ids: all)
      Ml::DceEmissionJob.perform_later(emission.id)
      { order_ids: all, emission: emission.summary }
    rescue ActiveRecord::RecordNotUnique
      { order_ids: list.map(&:order_id), emission: nil, blocked: { order_id: list.first.order_id, reason: REASONS["active"] } }
    end

    def client_for(account)
      Ml::OAuth.refresh!(account)
      Ml::Client.new(access_token: account.access_token)
    end
  end
end
