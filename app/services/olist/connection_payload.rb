# Situação da conexão da empresa com o Olist ERP, como as telas a mostram (sem tokens).
# Usada em GET /api/olist e no cartão do Olist em Configurações › ERP (GET /api/erp).
module Olist
  module ConnectionPayload
    def self.call(company)
      connection = company.olist_connection
      return { configured: Olist::OAuth.configured?, connected: false } if connection.nil?

      {
        configured: Olist::OAuth.configured?,
        connected: connection.status == "active",
        status: connection.status,
        error: connection.last_error,
        connected_at: connection.created_at,
        connected_by: connection.connected_by_user&.name,
        access_expires_at: connection.expires_at,
        refresh_expires_at: connection.refresh_expires_at,
        products_count: company.olist_products.count,
        costs: { status: connection.costs_status, checked_at: connection.costs_checked_at },
        # token da API v2 (notas de devolução): nunca volta para a tela, só os 4 últimos caracteres
        api_v2: { saved: connection.api_v2_token.present?, hint: connection.api_v2_token.to_s.last(4).presence,
                  status: connection.api_v2_status, account: connection.api_v2_account, checked_at: connection.api_v2_checked_at },
        last_sync: (run = company.olist_sync_runs.recent.first) && run_payload(run)
      }
    end

    def self.run_payload(run)
      {
        id: run.id, trigger: run.trigger, status: run.status, products_count: run.products_count,
        error: run.error, started_at: run.started_at, finished_at: run.finished_at
      }
    end
  end
end
