# Envios ao Full a caminho (26/12/2026, pedido do dono). Grava só no Lunna; o ML é só lido (conferência da chegada).
# GET   /api/full_inbounds?account_id=                 → envios a caminho e os fechados nos últimos 30 dias
# POST  /api/full_inbounds?account_id= {reference, sent_at, lines: [{item_id, quantity}]} → registra um envio a caminho
# PATCH /api/full_inbounds/:id?account_id= {status: "recebido"|"cancelado"} → fecha à mão
# POST  /api/full_inbounds/refresh?account_id=         → confere agora no ML o que já chegou
# POST  /api/full_inbounds/parse?account_id= (files[]: PDFs do envio gerados pelo ML) → prévia de cada envio, sem gravar
#   (create com reference, expected_at e lines [{item_id, inventory_id, quantity}] grava; o mesmo envio não entra 2 vezes)
class FullInboundsController < ApplicationController
  include CurrentAccount

  def index
    scope = Current.account.ml_full_inbounds
    list = scope.a_caminho.order(sent_at: :desc).to_a + scope.where.not(status: "a_caminho").where("closed_at >= ?", 30.days.ago).order(closed_at: :desc).limit(30).to_a
    render json: { inbounds: list.map(&:as_json), in_transit: MlFullInbound.in_transit(Current.account).values.sum }
  end

  def create
    wanted = Array(params[:lines]).first(2000).filter_map do |l|
      l = l.respond_to?(:permit) ? l.permit(:item_id, :inventory_id, :quantity).to_h : l.to_h
      q = l["quantity"].to_i
      [ l["item_id"].to_s, q, l["inventory_id"].presence ] if q.positive? && l["item_id"].present?
    end
    items = Current.account.ml_items.where(item_id: wanted.map(&:first)).index_by(&:item_id)
    lines = wanted.group_by { |w| [ w[0], w[2] ] }.filter_map do |(id, inv), list|
      it = items[id]
      next unless it

      refs = Array(it.inventory_refs).map { |x| x["inventory_id"] }
      { "item_id" => id, "sku" => it.sku, "title" => it.title, "inventory_id" => refs.include?(inv) ? inv : Ml::Sync::FullInbounds.inventory_for(it),
        "quantity" => list.sum { |w| w[1] }, "received" => 0 }
    end
    return render(json: { error: "Informe ao menos um anúncio desta conta com quantidade." }, status: :unprocessable_entity) if lines.empty?

    reference = params[:reference].to_s.strip.first(60).presence
    if reference && (dup = Current.account.ml_full_inbounds.where(reference: reference).where.not(status: "cancelado").first)
      return render(json: { error: "O envio #{reference} já foi registrado em #{I18n.l(dup.created_at.to_date)}.", inbound: dup.as_json }, status: :conflict)
    end

    sent = (Time.zone.parse(params[:sent_at].to_s) rescue nil) || Time.current
    sent = Time.current if sent > Time.current
    expected = (Date.iso8601(params[:expected_at].to_s) rescue nil)
    inbound = Current.account.ml_full_inbounds.create!(reference: reference, sent_at: sent, expected_at: expected,
                                                       lines: lines, user_id: Current.user&.id)
    render json: inbound.as_json, status: :created
  end

  def parse
    files = Array(params[:files]).first(10)
    return render(json: { error: "Anexe o PDF dos produtos do envio gerado pelo Mercado Livre." }, status: :unprocessable_entity) if files.empty?

    render json: { files: files.map { |f| parse_file(f) } }
  end

  def update
    inbound = Current.account.ml_full_inbounds.find(params[:id])
    status = params[:status].to_s
    return render(json: { error: "Situação inválida." }, status: :unprocessable_entity) unless %w[recebido cancelado].include?(status)

    inbound.update!(status: status, closed_at: Time.current)
    render json: inbound.as_json
  end

  def refresh
    account = Current.account
    Ml::OAuth.refresh!(account)
    result = Ml::Sync::FullInbounds.call(Ml::Client.new(access_token: account.reload.access_token), account, force: true)
    render json: { checked: result.checked, notes: result.notes }
  rescue Ml::OAuth::Error
    render json: { error: "A conta do Mercado Livre precisa ser autorizada de novo." }, status: :unprocessable_entity
  end

  private

  def parse_file(file)
    name = file.respond_to?(:original_filename) ? file.original_filename : "arquivo"
    return { name: name, error: "Arquivo grande demais (máximo 10 MB)." } if file.size > 10.megabytes

    { name: name }.merge(Ml::FullInboundPdf.call(Current.account, file.tempfile || file))
  rescue Ml::FullInboundPdf::Error => e
    { name: name, error: e.message }
  end
end
