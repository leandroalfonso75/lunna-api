module Stock
  # Estoque do Lunna no ML (18/12/2026): depois de uma mudança no estoque de um produto, na hora, só os anúncios dos SKUs
  # afetados (o produto e os kits que usam ele); na conferência (00:00, 06:00, 12:00 e 18:00, sem produto), todos os
  # anúncios controlados pelo Lunna. Só nas contas com a opção ligada; só grava onde o número for diferente.
  class MlSyncJob < ApplicationJob
    queue_as :default

    def perform(company_id = nil, reason = "conferência", product_id = nil)
      scope = MlAccount.where(stock_sync_enabled: true, status: "active")
      scope = scope.where(company_id: company_id) if company_id
      skus = product_id && Stock::MlSync.affected_skus(CatalogProduct.find_by(id: product_id))
      return if product_id && skus.blank?

      scope.find_each do |account|
        Stock::MlSync.new(account).apply!(reason: reason, skus: skus)
      rescue StandardError => e
        Rails.logger.error("Stock::MlSyncJob #{account.nickname}: #{e.class}: #{e.message}")
      end
    end
  end
end
