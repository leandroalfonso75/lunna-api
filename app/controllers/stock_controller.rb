# Seção Estoque (pedido do usuário em 14/11/2026). Somente leitura.
# GET /api/stock/depot?account_id=&q=&view=&sort=&page=  → estoque do depósito (Olist) por SKU, com Full, cobertura e valor
# GET /api/stock/full?account_id=&q=&view=&sort=&dir=&page= → estoque Full e recomendações de reposição do ML
# POST /api/stock/full/sync?account_id=                  → relê as recomendações do Full agora (admin)
class StockController < ApplicationController
  include CurrentAccount
  allow_all_accounts only: %i[depot full] # "Todas as contas" nas seções gerais (15/12/2026)

  # Alterar: permissão "ver e alterar" da seção (SectionAuthorization, desde 08/12/2026).

  def depot
    render json: Painel::StockQuery.depot(Current.account, params)
  end

  def full
    render json: Painel::StockQuery.full(Current.account, params)
  end

  def sync_full
    Ml::FullReplenishmentJob.perform_later(Current.account.id)
    render json: { queued: true }, status: :accepted
  end
end
