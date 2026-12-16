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
