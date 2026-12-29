# Botão "Gerar etiquetas" da aba Faturado/Declarado de Vendas (28/12/2026, pedido do dono). Para as vendas marcadas, pede
# ao ML a etiqueta de cada envio (GET /shipment_labels, até 50 envios por chamada) num arquivo só: PDF ou ZPL (Zebra,
# num .zip). Não cria documento fiscal, mas o ML passa o envio para printed: a venda vai para Preparando envio.
#
# Uma etiqueta por envio: as vendas do mesmo carrinho dividem a mesma. Antes de gerar, o Lunna relê cada envio no ML
# (GET /shipments/{id}): só ready_to_print (ou printed, que é reimpressão) gera; qualquer outra recusa o pedido todo,
# com o motivo de cada venda. Full não tem etiqueta do vendedor. Uma conta por vez (cada conta tem o seu acesso ao ML).
# O formato escolhido fica guardado na conta (settings["label_format"]). LUNNA_ML_LABEL_WRITES=off desliga.
#
# Contas com DC-e (29/12/2026): o ML manda a DACE junto com cada etiqueta. A janela oferece "Gerar somente etiqueta de
# envio" (padrão) ou "Gerar etiqueta e DC-e"; a escolha fica na conta (settings["label_content"]). "Somente etiqueta" passa
# o arquivo por Ml::LabelSplitter, que devolve o completo quando não consegue separar com segurança.
module Ml
  class ShippingLabels
    MAX = 50
    FORMATS = { "pdf" => "pdf", "zpl" => "zpl2" }.freeze
    PRINTABLE = %w[ready_to_print printed].freeze

    Result = Struct.new(:ok, :carts, :blocked, :format, :dce_option, :content, :labels, keyword_init: true)
    CONTENTS = %w[label label_dce].freeze

    # Situação da etiqueta pela leitura guardada do envio: "ready" (gerar), "reprint" (já gerada) ou nil.
    def self.state(shipment)
      return nil if shipment.blank? || shipment["logistic_type"] == "fulfillment" || shipment["status"] != "ready_to_ship"

      { "ready_to_print" => "ready", "printed" => "reprint" }[shipment["substatus"]]
    end

    def self.reason(shipment)
      return "sem envio do Mercado Livre" if shipment.blank?
      return "Full: quem prepara e etiqueta é o Mercado Livre" if shipment["logistic_type"] == "fulfillment"

      case shipment["status"]
      when "pending", "handling" then "ainda não é o dia de postar (Em aberto)"
      when "ready_to_ship"
        case shipment["substatus"]
        when "invoice_pending" then "falta emitir a NF-e ou a DC-e (Aprovado), ou o ML ainda está liberando a etiqueta"
        when "waiting_for_carrier_authorization" then "documento emitido; aguardando o ML liberar a etiqueta (alguns segundos)"
        else "etiqueta já usada: o envio já está em preparo no ML"
        end
      when "cancelled" then "envio cancelado"
      when "delivered" then "já entregue"
      else "já enviada"
      end
    end

    def initialize(accounts)
      @accounts = Array(accounts).index_by(&:id)
    end

    # Confere no ML (envio relido agora) e diz o que sai. => Result
    def preview(order_ids)
      orders = MlOrder.where(ml_account_id: @accounts.keys, order_id: Array(order_ids).map(&:to_i).uniq).to_a
      blocked = (Array(order_ids).map(&:to_i).uniq - orders.map(&:order_id)).map { |id| { order_id: id, reason: "venda não encontrada nesta conta" } }
      blocked << { order_id: orders.first.order_id, reason: "escolha as vendas de uma conta por vez" } if orders.map(&:ml_account_id).uniq.size > 1

      carts = []
      orders.group_by(&:shipping_id).each do |shipping_id, list|
        shipment = shipping_id && fresh(list)
        state = self.class.state(shipment)
        if state
          carts << { shipping_id: shipping_id, pack_id: list.first.pack_id, order_ids: list.map(&:order_id).sort, reprint: state == "reprint" }
        else
          reason = self.class.reason(shipment)
          list.each { |o| blocked << { order_id: o.order_id, reason: reason } }
        end
      rescue Ml::Client::Error => e
        list.each { |o| blocked << { order_id: o.order_id, reason: "não deu para ler o envio no ML agora (#{e.status || 'sem resposta'})" } }
      end
      blocked << { order_id: carts[MAX][:order_ids].first, reason: "até #{MAX} envios por vez" } if carts.size > MAX

      account = account_of(orders)
      Result.new(ok: blocked.empty? && carts.any?, carts: carts, blocked: blocked, format: account&.label_format,
                 dce_option: account&.content_declaration? || false, content: account&.label_content)
    end

    # Gera o arquivo de todas as etiquetas. => [corpo, content-type, nome do arquivo, Result]
    # content: "label" (sem a DACE) ou "label_dce"; só vale nas contas com DC-e. Result#labels: :label_only (DACE tirada),
    # :no_dce (o arquivo não tinha DACE), :full_fallback (não deu para separar: arquivo completo) ou :full (pedido assim).
    def generate(order_ids, format:, content: nil)
      format = FORMATS.key?(format.to_s) ? format.to_s : "pdf"
      result = preview(order_ids)
      return [ nil, nil, nil, result ] unless result.ok

      account = @accounts[MlOrder.find_by(order_id: result.carts.first[:order_ids].first).ml_account_id]
      shipping_ids = result.carts.map { |c| c[:shipping_id] }
      body, type = client_for(account).shipment_labels(shipping_ids, response_type: FORMATS[format])
      saved = { "label_format" => format }
      result.labels = :full
      if account.content_declaration?
        content = CONTENTS.include?(content.to_s) ? content.to_s : account.label_content
        saved["label_content"] = content
        if content == "label"
          split = Ml::LabelSplitter.call(body, format: format, shipping_ids: shipping_ids)
          body = split.body
          result.labels = split.status
        end
      end
      account.update_columns(settings: (account.settings || {}).merge(saved))
      Ml::Sync::Shipments.refresh_soon!(result.carts.flat_map { |c| c[:order_ids] }) # vão para Preparando envio
      Ml::ShipmentRefreshJob.perform_later(account.id, result.carts.map { |c| c[:shipping_id] }, wait_while: %w[ready_to_print])
      name = "etiquetas-#{account.nickname.to_s.parameterize}-#{Time.current.in_time_zone('America/Sao_Paulo').strftime('%Y%m%d-%H%M')}"
      [ body, type.presence || (format == "pdf" ? "application/pdf" : "application/zip"), "#{name}.#{format == 'pdf' ? 'pdf' : 'zip'}", result ]
    end

    private

    # Relê o envio no ML e atualiza a leitura guardada das vendas dele (situação e etapa).
    def fresh(list)
      order = list.first
      live = client_for(@accounts[order.ml_account_id]).shipment(order.shipping_id)
      MlOrder.where(shipping_id: order.shipping_id).find_each do |o|
        o.update_columns(shipment: (o.shipment || {}).merge(live.slice("status", "substatus", "logistic_type", "status_history")))
      end
      (order.shipment || {}).merge(live.slice("status", "substatus", "logistic_type"))
    end

    def account_of(orders) = orders.first && @accounts[orders.first.ml_account_id]

    def client_for(account)
      @clients ||= {}
      @clients[account.id] ||= begin
        Ml::OAuth.refresh!(account)
        Ml::Client.new(access_token: account.access_token)
      end
    end
  end
end
