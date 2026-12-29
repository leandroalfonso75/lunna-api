# Botão "Gerar etiquetas" da aba Faturado/Declarado de Vendas (28/12/2026), "ver e alterar". Ver Ml::ShippingLabels.
# POST /api/sales/shipping_labels/preview?account_id= order_ids[] → relê os envios no ML e diz o que sai (por envio),
#   o que não sai (motivo de cada venda) e o formato guardado da conta.
# POST /api/sales/shipping_labels?account_id= order_ids[], label_format (pdf | zpl) → o arquivo com todas as etiquetas;
#   alguma venda que não pode ter etiqueta recusa tudo (422, como no preview). label_content (label | label_dce) nas contas
#   com DC-e; o cabeçalho X-Lunna-Labels diz o que saiu (label_only, no_dce, full_fallback ou full).
class ShippingLabelsController < ApplicationController
  include CurrentAccount
  allow_all_accounts only: %i[preview create] # "Todas as contas" em Vendas: uma conta por vez (o serviço confere)

  def preview
    return render_errors([ "Escolha as vendas." ], status: :unprocessable_entity) if ids.empty?

    render json: service.preview(ids).to_h
  end

  def create
    return render_errors([ "Escolha as vendas." ], status: :unprocessable_entity) if ids.empty?

    body, type, name, result = service.generate(ids, format: params[:label_format], content: params[:label_content])
    return render(json: result.to_h, status: :unprocessable_entity) unless body

    response.headers["X-Lunna-Labels"] = result.labels.to_s

    send_data body, type: type, filename: name, disposition: "attachment"
  rescue Ml::Client::Error => e
    render_errors([ label_error(e) ], status: :bad_gateway)
  end

  private

  def ids = Array(params[:order_ids]).map(&:to_s).compact_blank

  def service
    accounts = Current.account.is_a?(AccountGroup) ? Current.account.accounts : [ Current.account ]
    Ml::ShippingLabels.new(accounts)
  end

  def label_error(error)
    return "Geração de etiquetas desligada neste ambiente (LUNNA_ML_LABEL_WRITES=off)." if error.is_a?(Ml::Client::LabelWritesBlocked)

    detail = error.message.split("—").last.to_s.strip.truncate(300)
    "O Mercado Livre não gerou as etiquetas (#{error.status || 'sem resposta'}): #{detail}"
  end
end
