# Conexão do Olist ERP da empresa e sincronização dos produtos (nada aparece no painel ainda).
#   GET    /api/olist           → estado da conexão (logado)
#   POST   /api/olist/authorize → {url} para o admin autorizar no Olist
#   DELETE /api/olist           → desconecta (admin)
#   POST   /api/olist/sync      → pede a atualização dos produtos agora (logado)
#   GET    /api/olist/sync_runs → últimas sincronizações (logado)
#   PUT    /api/olist/api_v2_token      → grava o token da API v2 depois de testá-lo (admin; {token})
#   POST   /api/olist/api_v2_token/test → testa de novo o token gravado (admin; só consulta os dados da conta)
#   DELETE /api/olist/api_v2_token      → apaga o token (admin)
class OlistController < ApplicationController
  before_action :require_admin!, only: [ :authorize, :destroy, :save_api_v2_token, :test_api_v2_token, :destroy_api_v2_token ]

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

  # Token da API v2 do Olist (notas de devolução, 22/12/2026). Testado antes de gravar; gravado cifrado.
  def save_api_v2_token
    connection = Current.company.olist_connection
    return render_errors([ "Conecte o Olist antes de informar o token da API v2." ], status: :unprocessable_content) unless connection

    token = params[:token].to_s.strip
    return render_errors([ "Informe o token." ], status: :unprocessable_content) if token.blank?

    result = Olist::ApiV2.new(token).check
    return render_errors([ "O Olist recusou o token: #{result[:error]}." ], status: :unprocessable_content) unless result[:ok]

    connection.update!(api_v2_token: token, api_v2_status: "ok", api_v2_account: result[:account], api_v2_checked_at: Time.current)
    render json: { olist: Olist::ConnectionPayload.call(Current.company) }
  end

  def test_api_v2_token
    connection = Current.company.olist_connection
    return render_errors([ "Nenhum token da API v2 gravado." ], status: :unprocessable_content) if connection&.api_v2_token.blank?

    result = Olist::ApiV2.new(connection.api_v2_token).check
    connection.update!(api_v2_status: result[:ok] ? "ok" : "error", api_v2_checked_at: Time.current,
                       api_v2_account: result[:account] || connection.api_v2_account)
    return render_errors([ "O Olist recusou o token: #{result[:error]}." ], status: :unprocessable_content) unless result[:ok]

    render json: { olist: Olist::ConnectionPayload.call(Current.company) }
  end

  def destroy_api_v2_token
    Current.company.olist_connection&.update!(api_v2_token: nil, api_v2_status: nil, api_v2_account: nil, api_v2_checked_at: nil)
    head :no_content
  end

  private

  def run_payload(run) = Olist::ConnectionPayload.run_payload(run)
end
