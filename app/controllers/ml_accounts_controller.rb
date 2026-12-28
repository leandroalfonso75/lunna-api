# GET /api/ml_accounts (logado) → {ml_accounts}
# POST /api/ml_accounts/authorize (admin) → 200 {url}
# POST /api/ml_accounts/connect (admin) → termina o OAuth a partir do
#   {code, state} que o front recebeu do GET /auth/ml/callback (DECISOES §5)
# DELETE /api/ml_accounts/:id (admin) → 204 (apaga a conta; FKs cascateiam os dados)
class MlAccountsController < ApplicationController
  before_action :require_admin!, only: [ :authorize, :connect, :destroy ]

  def index
    render json: { ml_accounts: Current.company.ml_accounts.order(:created_at).map { |account| ml_account_payload(account) } }
  end

  # PATCH /api/ml_accounts/:id → configurações da conta (admin): ROAS Objetivo do Ads ligado/desligado e o valor;
  # perfil fiscal (pf, pj_nao_contribuinte, pj_contribuinte; vazio = automático), que decide se a conta usa DC-e.
  def update
    return render_errors([ "sem permissão" ], status: :forbidden) unless Current.user&.admin?

    account = Current.company.ml_accounts.find(params[:id])
    attrs = params.permit(:ads_roas_target_enabled, :ads_roas_target, :cost_source, :fiscal_profile).to_h
    attrs["fiscal_profile"] = attrs["fiscal_profile"].presence if attrs.key?("fiscal_profile")
    attrs["ads_roas_target"] = attrs["ads_roas_target"].to_s.tr(",", ".").presence if attrs.key?("ads_roas_target")
    if ActiveModel::Type::Boolean.new.cast(attrs["ads_roas_target_enabled"]) && (attrs["ads_roas_target"] || account.ads_roas_target).blank?
      return render_errors([ "Informe o ROAS Objetivo para ligar." ], status: :unprocessable_content)
    end

    account.update!(attrs)
    render json: { ml_account: ml_account_payload(account) }
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Conta não encontrada." ], status: :not_found)
  rescue ActiveRecord::RecordInvalid => e
    render_errors(e.record.errors.full_messages, status: :unprocessable_content)
  end

  # PATCH /api/ml_accounts/:id/settings (admin) → configurações da conta: impostos, margens, custo de Ads (Anúncios),
  # limite de Ads e regras de Promoções (mesmos nomes e regras de validação da empresa). 15/12/2026.
  def update_settings
    return render_errors([ "sem permissão" ], status: :forbidden) unless Current.user&.admin?

    account = Current.company.ml_accounts.find(params[:id])
    save_settings!(account, settings_params.to_h)
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Conta não encontrada." ], status: :not_found)
  end

  # POST /api/ml_accounts/:id/settings/copy {from_account_id} (admin) → copia as configurações de outra conta
  def copy_settings
    return render_errors([ "sem permissão" ], status: :forbidden) unless Current.user&.admin?

    account = Current.company.ml_accounts.find(params[:id])
    source = Current.company.ml_accounts.find(params.require(:from_account_id))
    values = MlAccount::SETTING_FIELDS.to_h { |f| [ f, source.setting(f) ] }
    save_settings!(account, values)
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Conta não encontrada." ], status: :not_found)
  end

  def authorize
    unless Ml::OAuth.configured?
      return render_errors([ "Integração com o Mercado Livre não configurada." ], status: :unprocessable_content)
    end

    MlOauthState.expired.delete_all
    state = MlOauthState.create!(state: SecureRandom.uuid, company: Current.company, user: Current.user)

    render json: { url: Ml::OAuth.authorize_url(state.state) }
  end

  # O state só é aceito pelo mesmo usuário/empresa que o gerou (DECISOES §5)
  # — impede que outra pessoa "queime" o state de alguém, mesmo dentro da
  # mesma empresa.
  def connect
    outcome = consume_state(params[:state])

    case outcome[:result]
    when :invalid
      return oauth_error("expirada", "Autorização expirada. Tente conectar de novo.", status: :unprocessable_content)
    when :forbidden
      return oauth_error("sem_permissao", "Essa autorização foi iniciada por outro usuário. Gere um novo link de conexão.", status: :forbidden)
    end

    finish_connection(company_id: outcome[:company_id], user_id: outcome[:user_id])
  rescue => e
    Rails.logger.error("Ml::OAuth connect: erro inesperado (#{e.class})")
    oauth_error("erro", "Não foi possível concluir a conexão com o Mercado Livre. Tente novamente.", status: :unprocessable_content)
  end

  def destroy
    Current.company.ml_accounts.find(params[:id]).destroy!
    head :no_content
  end

  private

  def settings_params
    params.permit(*(MlAccount::SETTING_FIELDS - %w[promo_schedule_days]), promo_schedule_days: [])
  end

  # valida com as mesmas regras da empresa (a empresa "vista pela conta" com os valores novos) e grava na conta
  def save_settings!(account, values)
    days = values["promo_schedule_days"]
    values = values.merge("promo_schedule_days" => days.map { |d| d.to_s.match?(/\A\d+\z/) ? d.to_i : d }) if days.is_a?(Array)
    view = account.settings_company(values)
    return render_errors(view.errors.full_messages, status: :unprocessable_content) unless view.valid?

    stored = MlAccount::SETTING_FIELDS.to_h { |f| [ f, json_value(view.public_send(f)) ] }
    before = account[:settings].to_h.slice("tax_pct", "min_margin_pct", "max_margin_pct")
    account.update!(settings: account[:settings].to_h.merge(stored))
    # impostos e margens mudam o lucro das métricas da conta
    Painel::ItemMetrics.refresh(account) if before != stored.slice("tax_pct", "min_margin_pct", "max_margin_pct")
    render json: { ml_account: ml_account_payload(account.reload) }
  end

  def json_value(v) = v.is_a?(BigDecimal) ? v.to_f : v

  def finish_connection(company_id:, user_id:)
    unless Ml::OAuth.configured?
      return oauth_error("erro_config", "Integração com o Mercado Livre não configurada.", status: :unprocessable_content)
    end

    begin
      data = Ml::OAuth.exchange_code(params[:code])
    rescue Ml::OAuth::Error => e
      Rails.logger.error("Ml::OAuth connect: falha ao trocar code (#{e.class})")
      return oauth_error("erro", "Não foi possível concluir a conexão com o Mercado Livre. Tente novamente.", status: :unprocessable_content)
    end

    if data["refresh_token"].blank?
      return oauth_error("sem_offline_access",
        "O aplicativo precisa da permissão offline_access no Mercado Livre. Autorize de novo.",
        status: :unprocessable_content)
    end

    me = Ml::Client.new(access_token: data["access_token"]).me
    seller_id = data["user_id"] || me["id"]

    account = MlAccount.find_or_initialize_by(seller_id: seller_id)
    if account.persisted? && account.company_id != company_id
      return oauth_error("outra_empresa", "Essa conta do Mercado Livre já está conectada a outra empresa.", status: :conflict)
    end
    # limite de contas do plano (23/12/2026): só para conta nova; reconectar uma conta da empresa sempre pode
    if account.new_record? && (msg = Billing::AccountLimit.blocked_message(Company.find(company_id)))
      return oauth_error("limite_contas", msg, status: :unprocessable_content)
    end

    # conta nova (15/12/2026): começa com as configurações da conta mais antiga da empresa (impostos, margens, despesas,
    # Anúncios, Ads, Promoções); sem outra conta, com as da empresa. Dá para trocar em Configurações › "Copiar de outra conta".
    if account.new_record?
      base = MlAccount.where(company_id: company_id).order(:created_at).first
      account.settings = base[:settings].to_h if base
    end

    account.assign_attributes(
      company_id: company_id,
      nickname: me["nickname"],
      access_token: data["access_token"],
      refresh_token: data["refresh_token"],
      expires_at: Time.current + (data["expires_in"] || 21_600),
      scope: data["scope"],
      status: "active",
      last_error: nil,
      auth_retry_count: 0,
      auth_retry_at: nil,
      connected_by_user_id: user_id
    )
    account.save!

    Ml::SyncJob.perform_later(account.id)

    render json: { code: "conectada", ml_account: ml_account_payload(account) }
  end

  # Busca com lock e, se o state existir, não estiver expirado e for do
  # mesmo usuário/empresa autenticados, consome (apaga) na hora — uso único.
  # Em qualquer outro caso o state é preservado (o expirado por hygiene já é
  # limpo em `authorize`; o de outro usuário/empresa fica intacto de
  # propósito, pra não deixar um terceiro queimar o state de outra pessoa).
  def consume_state(token)
    MlOauthState.transaction do
      state = MlOauthState.lock.find_by(state: token)
      next { result: :invalid } if state.nil? || state.created_at < MlOauthState::TTL.ago
      next { result: :forbidden } if state.user_id != Current.user.id || state.company_id != Current.company.id

      company_id = state.company_id
      user_id = state.user_id
      state.destroy!

      { result: :ok, company_id: company_id, user_id: user_id }
    end
  end

  def oauth_error(code, message, status:)
    render json: { errors: [ message ], code: code }, status: status
  end
end
