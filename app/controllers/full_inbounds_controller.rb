# Envios ao Full a caminho (26/12/2026, pedido do dono). Grava só no Lunna; o ML é só lido (conferência da chegada).
# GET   /api/full_inbounds?account_id=                 → envios a caminho e os fechados nos últimos 30 dias
# POST  /api/full_inbounds?account_id= {reference, sent_at, lines: [{item_id, quantity}]} → registra um envio a caminho
# PATCH /api/full_inbounds/:id?account_id= {status: "recebido"|"cancelado"} → fecha à mão
# POST  /api/full_inbounds/refresh?account_id=         → confere agora no ML o que já chegou
class FullInboundsController < ApplicationController
  include CurrentAccount

  def index
    scope = Current.account.ml_full_inbounds
    list = scope.a_caminho.order(sent_at: :desc).to_a + scope.where.not(status: "a_caminho").where("closed_at >= ?", 30.days.ago).order(closed_at: :desc).limit(30).to_a
    render json: { inbounds: list.map(&:as_json), in_transit: MlFullInbound.in_transit(Current.account).values.sum }
  end

  def create
    wanted = Array(params[:lines]).first(2000).filter_map do |l|
      l = l.respond_to?(:permit) ? l.permit(:item_id, :quantity).to_h : l.to_h
      q = l["quantity"].to_i
      [ l["item_id"].to_s, q ] if q.positive? && l["item_id"].present?
    end
    items = Current.account.ml_items.where(item_id: wanted.map(&:first)).index_by(&:item_id)
    lines = wanted.group_by(&:first).filter_map do |id, pairs|
      it = items[id]
      next unless it

      { "item_id" => id, "sku" => it.sku, "title" => it.title, "inventory_id" => Ml::Sync::FullInbounds.inventory_for(it),
        "quantity" => pairs.sum(&:last), "received" => 0 }
    end
    return render(json: { error: "Informe ao menos um anúncio desta conta com quantidade." }, status: :unprocessable_entity) if lines.empty?

    sent = (Time.zone.parse(params[:sent_at].to_s) rescue nil) || Time.current
    sent = Time.current if sent > Time.current
    inbound = Current.account.ml_full_inbounds.create!(reference: params[:reference].to_s.strip.first(60).presence, sent_at: sent,
                                                       lines: lines, user_id: Current.user&.id)
    render json: inbound.as_json, status: :created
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
end
