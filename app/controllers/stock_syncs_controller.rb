# Estoque do Lunna no anúncio do Mercado Livre (17/12/2026), por conta.
# GET   /api/stock_sync?account_id=          → ligado?, o que mudaria agora (prévia) e o histórico recente
# PATCH /api/stock_sync?account_id= {enabled, erp, reactivate} (admin) → liga/desliga; ao ligar, já grava a prévia no ML
# POST  /api/stock_sync/run?account_id= (admin)      → grava agora o que estiver diferente
# 22/12/2026: erp = incluir os SKUs do ERP (conta sem a integração do Olist); reactivate = anúncios pausados por falta de
# estoque também recebem o estoque do ERP (o ML os reativa). A prévia de cada opção desligada vem em erp_preview e
# reactivate_preview, para o usuário ver o que mudaria antes de ligar.
class StockSyncsController < ApplicationController
  include CurrentAccount
  before_action :require_admin!, only: %i[update run]

  def show
    render json: payload
  end

  def update
    account = Current.account
    changes = {}
    %i[enabled erp reactivate].each do |key|
      next unless params.key?(key)

      changes[{ enabled: :stock_sync_enabled, erp: :stock_sync_erp, reactivate: :stock_sync_reactivate }[key]] =
        ActiveModel::Type::Boolean.new.cast(params[key]) == true
    end
    account.update!(changes)
    turned_on = changes.any? { |_, v| v }
    updated = turned_on && account.stock_sync_enabled ? Stock::MlSync.new(account).apply!(reason: "ligado por #{Current.user.name}") : 0
    render json: payload.merge(updated: updated)
  end

  def run
    render json: payload.merge(updated: Stock::MlSync.new(Current.account).apply!(reason: "atualizar agora (#{Current.user.name})"))
  end

  private

  def payload
    account = Current.account
    targets = Stock::MlSync.new(account).targets
    {
      enabled: account.stock_sync_enabled, erp: account.stock_sync_erp, reactivate: account.stock_sync_reactivate,
      simulated: Stock::MlSync.writes_blocked?,
      listings: targets.size, erp_listings: targets.count { |t| t[:source] == "erp" },
      plan: targets.reject { |t| t[:current] == t[:target] },
      erp_preview: (preview(erp: true).select { |t| t[:source] == "erp" } unless account.stock_sync_erp),
      reactivate_preview: (preview(erp: true, reactivate: true).select { |t| t[:paused] } if account.stock_sync_erp && !account.stock_sync_reactivate),
      log: account.ml_stock_syncs.order(created_at: :desc).limit(50)
             .map { |l| l.attributes.slice("item_id", "variation_id", "sku", "before", "after", "reason", "ok", "error", "created_at") }
    }
  end

  def preview(**opts) = Stock::MlSync.new(Current.account, **opts).plan
end
