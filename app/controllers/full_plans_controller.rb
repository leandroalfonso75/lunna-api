# "Montar envio Full" (16/12/2026) — 1ª etapa, só leitura:
# POST /api/full_plan?account_id=  {item_ids[], cover_days, base_days, zero_sales} → sugestão por variação
# POST /api/full_plan/sheet?account_id= {kind: "envio"|"compra", rows: [{item_id, sku, title, send, missing, unit_cost}]}
#   → planilha .xlsx (o envio, com as quantidades que o usuário ajustou; ou a lista de compra)
class FullPlansController < ApplicationController
  include CurrentAccount

  def create
    render json: Painel::FullPlan.call(Current.account, item_ids: params[:item_ids], cover_days: params[:cover_days],
                                                        base_days: params[:base_days], zero_sales: params[:zero_sales])
  end

  # GET /api/full_plan/candidates?account_id=&cover_days=&base_days=&zero_sales= → os anúncios da conta com sugestão
  def candidates
    render json: Painel::FullPlan.candidates(Current.account, cover_days: params[:cover_days], base_days: params[:base_days], zero_sales: params[:zero_sales])
  end

  # GET /api/full_plan/search?account_id=&q= → anúncios para o plano, um por grupo de variações (16/12/2026): busca pelo
  # número do anúncio (MLB), número do grupo (família), SKU ou título
  def search
    q = params[:q].to_s.strip
    return render json: { results: [] } if q.length < 2

    like = "%#{ActiveRecord::Base.sanitize_sql_like(q)}%"
    scope = Current.account.ml_items.where.not(status: "closed")
                   .where("item_id ILIKE :l OR family_id = :q OR sku ILIKE :l OR title ILIKE :l OR family_name ILIKE :l", l: like, q: q)
                   .order(Arel.sql("sold_quantity DESC NULLS LAST")).limit(300).to_a
    groups = scope.group_by { |i| i.family_id.presence || i.item_id }.first(20)
    counts = MlItem.where(ml_account_id: Current.account.id, family_id: groups.map(&:first)).where.not(status: "closed").group(:family_id).count
    render json: { results: groups.map do |key, items|
      it = items.first
      { item_id: it.item_id, family_id: it.family_id, title: it.family_name.presence || it.title, sku: items.size == 1 ? it.sku : nil,
        thumbnail: it.thumbnail, variations: it.family_id.present? ? counts[it.family_id].to_i : 1, logistic_type: it.logistic_type }
    end }
  end

  def sheet
    rows = Array(params[:rows]).first(2000).map { |r| r.permit(:item_id, :sku, :title, :send, :missing, :unit_cost).to_h }
    compra = params[:kind].to_s == "compra"
    data = compra ? purchase_rows(rows) : send_rows(rows)
    name = compra ? "lista-de-compra" : "envio-full"
    send_data Catalog::Xlsx.write([ { name: compra ? "Compra" : "Envio Full", rows: data, header: true, widths: compra ? [ 22, 60, 14, 14, 14 ] : [ 22, 18, 60, 12 ] } ]),
              filename: "#{name}-#{Current.account.nickname.to_s.parameterize}-#{Date.current.iso8601}.xlsx", disposition: "attachment",
              type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
  end

  private

  def send_rows(rows)
    list = rows.select { |r| r["send"].to_i.positive? }
    [ [ "SKU", "Anúncio", "Título", "Quantidade" ] ] + list.map { |r| [ r["sku"].to_s, r["item_id"].to_s, r["title"].to_s, r["send"].to_i ] } +
      [ [ "", "", "Total", list.sum { |r| r["send"].to_i } ] ]
  end

  def purchase_rows(rows)
    list = rows.select { |r| r["missing"].to_i.positive? }
    [ [ "SKU", "Título", "Falta comprar", "Custo unitário", "Custo total" ] ] +
      list.map { |r| c = r["unit_cost"].presence&.to_f; [ r["sku"].to_s, r["title"].to_s, r["missing"].to_i, c ? c.round(2) : "", c ? (c * r["missing"].to_i).round(2) : "" ] } +
      [ [ "", "Total", list.sum { |r| r["missing"].to_i }, "", list.sum { |r| r["unit_cost"].to_f * r["missing"].to_i }.round(2) ] ]
  end
end
