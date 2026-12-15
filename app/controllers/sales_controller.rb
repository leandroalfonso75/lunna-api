# GET /api/sales?account_id= → vendas (pedidos) do Mercado Livre com filtros, totais e série diária.
# GET /api/sales/:id?account_id=&period= (ou from/to) → um pedido com tudo o que a API entrega (pagamentos, itens, envio).
# POST /api/sales/sync?account_id= (admin) → baixa de novo os últimos 3 meses (pedidos + envios).
class SalesController < ApplicationController
  include CurrentAccount
  allow_all_accounts only: %i[index] # "Todas as contas" nas seções gerais (15/12/2026)

  # Alterar: permissão "ver e alterar" da seção (SectionAuthorization, desde 08/12/2026).

  def index
    render json: Painel::SalesQuery.call(Current.account, params, reveal_doc: Current.user.can_view_full_doc?)
  end

  def show
    render json: Painel::SalesQuery.detail(Current.account, params[:id], params, reveal_doc: Current.user.can_view_full_doc?)
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Venda não encontrada." ], status: :not_found)
  end

  def sync
    Ml::SalesBackfillJob.perform_later(Current.account.id)
    render json: { queued: true }, status: :accepted
  end
end
