# Textos em português para o que a API de reclamações e devoluções do Mercado Livre manda em código (21/12/2026, pedido
# do dono: a tela mostrava "dispute / opened por complainant", "generate_replace" e o JSON da devolução). Valor que não
# estiver aqui vira texto legível ("generate x" → "Generate x"), nunca o código cru sozinho.
module Painel
  module ClaimLabels
    module_function

    WHO = { "complainant" => "Comprador", "buyer" => "Comprador", "respondent" => "Você", "seller" => "Você",
            "mediator" => "Mercado Livre", "internal" => "Mercado Livre" }.freeze
    BY = { "complainant" => "pelo comprador", "buyer" => "pelo comprador", "respondent" => "por você", "seller" => "por você",
           "mediator" => "pelo Mercado Livre", "internal" => "pelo Mercado Livre" }.freeze
    STAGES = { "claim" => "Reclamação", "dispute" => "Mediação", "recontact" => "Recontato", "none" => "Solicitação" }.freeze

    # o que cada um fez (no passado), para o histórico de ações
    ACTIONS = {
      "add_shipping_evidence" => "enviou o comprovante de envio", "allow_return" => "liberou a devolução",
      "allow_return_label" => "liberou a etiqueta de devolução", "allow_partial_refund" => "ofereceu reembolso parcial",
      "cancel_return" => "cancelou a devolução", "cancel_return_to_regenerate" => "cancelou a devolução para gerar outra",
      "change_resolution" => "mudou a solução", "change_typification" => "mudou o motivo da reclamação",
      "close_claim" => "encerrou a reclamação", "confirm_shortage_shipment_shipped" => "confirmou o envio do item em falta",
      "confirm_shortage_shipment_not_shipped" => "informou que não vai enviar o item em falta",
      "create_new_resolution" => "propôs uma nova solução", "disallow_return" => "recusou a devolução",
      "generate_automatic_return" => "gerou a devolução automática", "generate_replace" => "pediu a troca do produto",
      "generate_return" => "gerou a devolução", "generate_return_async" => "gerou a devolução",
      "generate_return_label" => "gerou a etiqueta de devolução", "mediation_channel" => "abriu o canal de mediação",
      "open_claim" => "abriu a reclamação", "open_dispute" => "abriu a mediação", "open_none" => "abriu a solicitação",
      "partial_refund" => "fez um reembolso parcial", "ready_to_regenerate" => "preparou uma nova devolução",
      "recontact" => "reabriu o contato", "refund" => "reembolsou o comprador", "return_label_shipped" => "postou a devolução",
      "return_review_fail" => "revisou o produto devolvido e apontou problema", "return_review_ok" => "revisou o produto devolvido: tudo certo",
      "send_attachments" => "enviou anexos", "send_message_to_buyer" => "mandou mensagem ao comprador",
      "send_message_to_complainant" => "mandou mensagem ao comprador", "send_message_to_mediator" => "mandou mensagem ao Mercado Livre",
      "send_message_to_respondent" => "mandou mensagem a você", "send_potential_shipping" => "informou o envio",
      "set_contradictory" => "pediu a manifestação das duas partes", "set_culpability" => "definiu o responsável",
      "shortage_shipment_received" => "recebeu o item em falta"
    }.freeze

    RESOLUTION_STATUS = { "pending" => "aguardando resposta", "accepted" => "aceita", "rejected" => "recusada" }.freeze

    CLOSE_REASONS = {
      "item_returned" => "Produto devolvido", "no_bpp" => "Sem direito à Compra Garantida", "coverage_decision" => "Decisão de cobertura do Mercado Livre",
      "warehouse_decision" => "Decisão do centro de distribuição do Mercado Livre", "prefered_to_keep_product" => "O comprador preferiu ficar com o produto",
      "opened_claim_by_mistake" => "Aberta por engano", "timeout" => "Prazo encerrado", "product_delivered" => "Produto entregue",
      "worked_out_with_seller" => "Resolvida com você", "payment_refunded" => "Pagamento reembolsado", "other" => "Outro motivo",
      "seller_asked_to_close_claim" => "Você pediu para encerrar", "seller_did_not_help" => "O comprador disse que você não ajudou",
      "already_shipped" => "Produto já enviado", "return_expired" => "Prazo da devolução vencido", "seller_explained_functions" => "Você explicou como usar",
      "item_changed" => "Produto trocado", "return_cancelled" => "Devolução cancelada", "change_expired" => "Prazo da troca vencido",
      "low_cost" => "Baixo custo: o comprador fica com o produto", "reimbursed" => "Reembolsado", "respondent_timeout" => "Você não respondeu no prazo"
    }.freeze

    RETURN_STATUS = {
      "pending" => "Pendente", "label_generated" => "Etiqueta gerada: aguardando o comprador postar", "ready_to_ship" => "Pronta para postar",
      "shipped" => "A caminho", "delivered" => "Entregue", "not_delivered" => "Não entregue", "expired" => "Prazo de postagem vencido",
      "cancelled" => "Cancelada", "failed" => "Falhou", "closed" => "Encerrada"
    }.freeze
    RETURN_SUBTYPE = { "return_total" => "Devolução total", "return_partial" => "Devolução parcial", "low_cost" => "Baixo custo: sem devolver o produto" }.freeze
    MONEY = { "refunded" => "Devolvido ao comprador", "retained" => "Retido pelo Mercado Livre", "available" => "Liberado para você" }.freeze
    REFUND_AT = { "shipped" => "quando o comprador postar a devolução", "delivered" => "quando o produto chegar", "n/a" => nil }.freeze
    SHIPMENT_TYPE = { "return" => "Envio da devolução", "return_from_triage" => "Envio depois da triagem do Mercado Livre" }.freeze

    EVIDENCE = { "returns_evidence" => "Prova da devolução", "seller_culpability_evidence" => "Prova sobre a responsabilidade do vendedor",
                 "shipping_evidence" => "Comprovante de envio" }.freeze
    PARTS = { "detail" => "o que fazer", "devolution" => "a devolução", "messages" => "as mensagens", "reputation" => "a reputação",
              "evidences" => "as evidências", "reason" => "o motivo" }.freeze

    # "Prova da devolução: 1 anexo (foto.jpg)" / "Comprovante de envio: Correios, rastreio X"
    def evidence(e)
      e = e.to_h
      files = Array(e["attachments"]).map { |a| a["original_filename"] || a["filename"] }.compact
      info = [ e["shipping_company_name"], e["tracking_number"].present? ? "rastreio #{e['tracking_number']}" : nil,
               files.any? ? "#{files.size} #{files.size == 1 ? 'anexo' : 'anexos'} (#{files.first(3).join(', ')})" : nil ].compact_blank
      "#{EVIDENCE[e['type'].to_s] || humanize(e['type']) || 'Evidência'}: #{info.presence&.join(' · ') || 'sem anexos'}"
    end

    def part(key) = PARTS[key.to_s] || humanize(key).to_s.downcase

    def humanize(code) = code.to_s.tr("_", " ").squish.capitalize.presence
    def who(role) = WHO[role.to_s] || humanize(role) || "Alguém"
    def by(role) = BY[role.to_s] || (role.present? ? "por #{humanize(role).downcase}" : nil)

    # "Mediação aberta pelo comprador"
    def history(h)
      stage = STAGES[h["stage"].to_s] || humanize(h["stage"]) || "Reclamação"
      status = { "opened" => "aberta", "closed" => "encerrada" }[h["status"].to_s] || humanize(h["status"]).to_s.downcase
      status = status.sub(/a\z/, "o") if stage == "Recontato"
      [ stage, status, by(h["change_by"]) ].compact_blank.join(" ")
    end

    # "Comprador pediu a troca do produto"
    def action(a)
      what = ACTIONS[a["action_name"].to_s] || "fez: #{humanize(a['action_name']).to_s.downcase}"
      "#{who(a['player_role'])} #{what}"
    end

    def resolution_status(status) = RESOLUTION_STATUS[status.to_s] || humanize(status).to_s.downcase
    def close_reason(reason) = CLOSE_REASONS[reason.to_s] || humanize(reason)

    # A devolução em linhas "rótulo: valor" (o JSON fica só em "Dados completos do Mercado Livre")
    def devolution(d)
      return [] if d.blank?

      lines = []
      lines << [ "Situação", RETURN_STATUS[d["status"].to_s] || humanize(d["status"]) ]
      lines << [ "Tipo", RETURN_SUBTYPE[d["subtype"].to_s] || humanize(d["subtype"]) ] if d["subtype"].present?
      Array(d["orders"]).each do |o|
        qty = [ o["return_quantity"], o["total_quantity"] ].map { |q| q.to_f.round == q.to_f ? q.to_f.to_i : q }
        lines << [ "Produto", "#{o['item_id']}#{" · variação #{o['variation_id']}" if o['variation_id']} · devolve #{qty[0]} de #{qty[1]}" ]
      end
      money = MONEY[d["status_money"].to_s] || humanize(d["status_money"])
      at = REFUND_AT[d["refund_at"].to_s]
      lines << [ "Dinheiro", [ money, at && "(reembolso #{at})" ].compact.join(" ") ] if money
      Array(d["shipments"]).each do |s|
        dest = s["destination"].to_h
        addr = dest["shipping_address"].to_h
        place = dest["name"] == "warehouse" ? "centro de distribuição do Mercado Livre" :
                [ "seu endereço", [ addr.dig("city", "name"), addr.dig("state", "id").to_s.delete_prefix("BR-").presence ].compact_blank.join("/").presence ].compact.join(" em ")
        info = [ RETURN_STATUS[s["status"].to_s] || humanize(s["status"]), "para o #{place}",
                 s["tracking_number"].present? ? "rastreio #{s['tracking_number']}" : nil ].compact_blank.join(" · ")
        lines << [ SHIPMENT_TYPE[s["type"].to_s] || "Envio", info ]
      end
      lines.map! { |label, value| { label: label, value: value } }
      lines << { label: "Aberta em", date: d["date_created"] } if d["date_created"].present?
      lines << { label: "Encerrada em", date: d["date_closed"] } if d["date_closed"].present?
      lines
    end
  end
end
