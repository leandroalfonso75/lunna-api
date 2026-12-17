module Stock
  # Estoque do Lunna no ML: depois de uma mudança no estoque (company_id) ou na conferência periódica (sem argumentos),
  # atualiza as contas com a opção ligada.
  class MlSyncJob < ApplicationJob
    queue_as :default

    def perform(company_id = nil, reason = "conferência")
      scope = MlAccount.where(stock_sync_enabled: true, status: "active")
      scope = scope.where(company_id: company_id) if company_id
      scope.find_each do |account|
        Stock::MlSync.new(account).apply!(reason: reason)
      rescue StandardError => e
        Rails.logger.error("Stock::MlSyncJob #{account.nickname}: #{e.class}: #{e.message}")
      end
    end
  end
end
