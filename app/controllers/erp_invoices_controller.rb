# Nota fiscal no ERP a partir das vendas (17/12/2026), seção Vendas ("ver e alterar").
# POST /api/sales/erp_invoices/preview?account_id= → conferência: destinatário, itens, valores, o que falta, naturezas.
#   order_ids[], mode (venda | custo | outro), values { order_id => { item_id => valor } } no modo "outro".
# POST /api/sales/erp_invoices?account_id= → cria o pedido no ERP, gera e autoriza a nota de cada venda; nature_id.
class ErpInvoicesController < ApplicationController
  include CurrentAccount
  allow_all_accounts only: %i[preview create] # "Todas as contas" em Vendas: cada venda vai pela sua conta

  def preview
    render json: service.preview(order_ids, mode: params[:mode], values: values)
  end

  def create
    results = service.emit(order_ids, mode: params[:mode], values: values, nature_id: params[:nature_id])
    # a venda muda de aba (Aprovado → Faturado) quando o ML recebe a nota: relê o envio na próxima rodada
    Ml::Sync::Shipments.refresh_soon!(order_ids)
    MlOrder.where(order_id: order_ids).where.not(shipping_id: nil).pluck(:ml_account_id, :shipping_id).group_by(&:first).each do |account_id, rows|
      Ml::ShipmentRefreshJob.perform_later(account_id, rows.map(&:last)) # lê já, sem esperar a rodada
    end
    render json: { results: results }
  end

  private

  def service
    accounts = Current.account.is_a?(AccountGroup) ? Current.company.ml_accounts.to_a : [ Current.account ]
    Olist::SaleInvoice.new(Current.company, accounts, user: Current.user)
  end

  def order_ids
    ids = Array(params[:order_ids]).map(&:to_s).compact_blank
    raise ActionController::BadRequest, "Escolha as vendas." if ids.empty?

    ids
  end

  def values
    params[:values].respond_to?(:to_unsafe_h) ? params[:values].to_unsafe_h : {}
  end

  rescue_from ActionController::BadRequest do |e|
    render_errors([ e.message ], status: :unprocessable_entity)
  end
end
