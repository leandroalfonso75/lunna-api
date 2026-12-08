# Conexão do Olist ERP da empresa e sincronização dos produtos (nada aparece no painel ainda).
#   GET    /api/olist           → estado da conexão (logado)
#   POST   /api/olist/authorize → {url} para o admin autorizar no Olist
#   DELETE /api/olist           → desconecta (admin)
#   POST   /api/olist/sync      → pede a atualização dos produtos agora (logado)
#   GET    /api/olist/sync_runs → últimas sincronizações (logado)
class OlistController < ApplicationController
  before_action :require_admin!, only: [ :authorize, :destroy ]

  def show
    render json: { olist: Olist::ConnectionPayload.call(Current.company) }
  end

  def authorize
    unless Olist::OAuth.configured?
      return render_errors([ "Integração com o Olist ERP não configurada (OLIST_CLIENT_ID e OLIST_CLIENT_SECRET)." ], status: :unprocessable_content)
    end

    OlistOauthState.expired.delete_all
    state = OlistOauthState.create!(state: SecureRandom.uuid, company: Current.company, user: Current.user)

    render json: { url: Olist::OAuth.authorize_url(state.state) }
  end

  def destroy
    Current.company.olist_connection&.destroy!
    head :no_content
  end

  # Atualização pedida pelo usuário. Se já houver uma em andamento (a automática
  # roda a cada 3 min), devolve a que está rodando em vez de abrir outra.
  def sync
    connection = Current.company.olist_connection
    if connection.nil? || connection.reauth_required?
      return render_errors([ "Olist ERP não conectado." ], status: :unprocessable_content)
    end

    run, created = Olist::SyncProducts.start_run(connection, trigger: "manual", user: Current.user)
    Olist::SyncJob.perform_later(connection.id, run.id) if created

    render json: { sync_run: run_payload(run), already_running: !created }, status: created ? :accepted : :ok
  end

  def sync_runs
    runs = Current.company.olist_sync_runs.recent.limit(20)
    render json: { sync_runs: runs.map { |run| run_payload(run) } }
  end

  private

  def run_payload(run) = Olist::ConnectionPayload.run_payload(run)
end
