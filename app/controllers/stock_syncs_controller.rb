# Estoque do Lunna no anúncio do Mercado Livre (17/12/2026), por conta.
# GET   /api/stock_sync?account_id=          → ligado?, o que mudaria agora (prévia) e o histórico recente
# PATCH /api/stock_sync?account_id= {enabled} (admin) → liga/desliga; ao ligar, já grava a prévia no ML
# POST  /api/stock_sync/run?account_id= (admin)      → grava agora o que estiver diferente
class StockSyncsController < ApplicationController
  include CurrentAccount
  before_action :require_admin!, only: %i[update run]

  def show
    render json: payload
  end

  def update
    enabled = ActiveModel::Type::Boolean.new.cast(params[:enabled]) == true
    Current.account.update!(stock_sync_enabled: enabled)
    updated = enabled ? Stock::MlSync.new(Current.account).apply!(reason: "ligado por #{Current.user.name}") : 0
    render json: payload.merge(updated: updated)
  end

  def run
    render json: payload.merge(updated: Stock::MlSync.new(Current.account).apply!(reason: "atualizar agora (#{Current.user.name})"))
  end

  private

  def payload
    sync = Stock::MlSync.new(Current.account)
    targets = sync.targets
    {
      enabled: Current.account.stock_sync_enabled, simulated: Stock::MlSync.writes_blocked?,
      listings: targets.size, plan: targets.reject { |t| t[:current] == t[:target] },
      log: Current.account.ml_stock_syncs.order(created_at: :desc).limit(50)
             .map { |l| l.attributes.slice("item_id", "variation_id", "sku", "before", "after", "reason", "ok", "error", "created_at") }
    }
  end
end
