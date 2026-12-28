# Monta à mão os hashes de resposta compartilhados entre controllers.
module Payloads
  extend ActiveSupport::Concern

  private

  def user_payload(user)
    { id: user.id, name: user.name, email: user.email, role: user.role, permissions: user.effective_permissions,
      platform_admin: user.platform_admin }
  end

  def company_payload(company)
    {
      id: company.id,
      name: company.name,
      document: company.document,
      phone: company.phone,
      owner_user_id: company.owner_user_id,
      lunna_stock: company.lunna_stock?,
      # Excluir conta: não para a conta da administração do Lunna (Accounts::DeleteCompany).
      deletable: !company.users.where(platform_admin: true).exists?,
      tax_pct: company.tax_pct.to_f,
      min_margin_pct: company.min_margin_pct.to_f,
      max_margin_pct: company.max_margin_pct&.to_f,
      promo_routine_enabled: company.promo_routine_enabled,
      promo_routine_mode: company.promo_routine_mode,
      promo_include_catalog: company.promo_include_catalog,
      ads_cost_days: company.ads_cost_days,
      ads_daily_budget_max: company.ads_daily_budget_max&.to_f,
      promo_schedule_hour: company.promo_schedule_hour,
      promo_schedule_days: company.promo_schedule_days,
      promo_margin_basis: company.promo_margin_basis,
      promo_price_target: company.promo_price_target,
      promo_allow_lightning: company.promo_allow_lightning,
      promo_limits_follow_product: company.promo_limits_follow_product,
      promo_renew_own_discount: company.promo_renew_own_discount,
      promo_max_discount_pct: company.promo_max_discount_pct&.to_f,
      abc_cut_a: company.abc_cut_a.to_f,
      abc_cut_b: company.abc_cut_b.to_f,
      group_up_pct: company.group_up_pct.to_f,
      group_down_pct: company.group_down_pct.to_f,
      fixed_expenses_pct: company.fixed_expenses_pct.to_f,
      # IA única do Lunna: a empresa só sabe se está disponível (chave e modelos ficam no Painel do Lunna)
      ai_configured: company.ai_configured?,
      # créditos para imagens com IA (22/12/2026): saldo e se a empresa não paga por imagens
      image_credits: Credits::Ledger.summary(company).slice(:balance, :free),
      # gerações de texto por IA no mês, pelo limite do plano (23/12/2026): aviso em 80%, bloqueio em 100%
      ai_text_usage: Ai::TextQuota.status(company),
      # marcas dos modelos em uso, para o logotipo ao lado dos botões de IA (19/12/2026): textos; imagens (gerar + conferir)
      ai_brands: { text: Ai::Platform.brands(Ai::Platform.text_model, Ai::Platform.vision_model),
                   image: Ai::Platform.brands(Ai::Platform.vision_model, Ai::Platform.image_model) },
      # ERP conectado à empresa (27/11/2026): a tela mostra o nome dele nos textos, em vez de um ERP fixo (multi-loja)
      erp: erp_payload(company)
    }
  end

  # Hoje o único adaptador de ERP é o Olist; outros (Bling, Upseller...) entram aqui com o próprio nome.
  def erp_payload(company)
    conn = company.olist_connection
    return nil unless conn

    { key: "olist", name: "Olist", status: conn.status }
  end

  def ml_account_payload(account)
    {
      id: account.id,
      seller_id: account.seller_id,
      cost_source: account.cost_source,
      # Perfil fiscal (28/12/2026): DC-e só para PF e PJ não contribuinte
      doc_type: account.doc_type,
      fiscal_profile: account[:fiscal_profile],
      effective_fiscal_profile: account.effective_fiscal_profile,
      state_tax_id_present: account.state_tax_id_present,
      content_declaration: account.content_declaration?,
      nickname: account.nickname,
      status: account.status,
      last_error: account.last_error,
      connected_at: account.created_at,
      ads_roas_target_enabled: account.ads_roas_target_enabled,
      ads_roas_target: account.ads_roas_target&.to_f,
      last_sync: last_sync_payload(account),
      # aviso "Mercado Livre sem atualizar desde HH:MM" (28/11/2026)
      last_ok_sync_at: account.ml_sync_runs.where(ok: true).maximum(:finished_at),
      auth_retrying: account.status == "reauth_required" && account.auth_retry_count < Ml::OAuth::AUTO_RETRIES,
      settings: account_settings_payload(account)
    }
  end

  # Configurações por conta (15/12/2026): os mesmos nomes da empresa, já com o valor da conta (ou o padrão da empresa)
  def account_settings_payload(account)
    c = account.settings_company
    company_payload(c).slice(*MlAccount::SETTING_FIELDS.map(&:to_sym))
  end

  def last_sync_payload(account)
    sync_run_payload(account.ml_sync_runs.order(started_at: :desc).first)
  end

  # Plano parado (worker caiu) sai como erro em vez de ficar "gerando" pra sempre.
  def ai_plan_payload(plan)
    stale = plan.stale?
    {
      id: plan.id,
      status: stale ? "error" : plan.status,
      text: plan.text,
      error: stale ? AiPlan::STALE_ERROR : plan.error,
      updated_at: plan.updated_at
    }
  end

  # Assinatura da empresa como a tela mostra (situação, ciclo, preço, teste e se pode usar o Lunna).
  def subscription_payload(company)
    sub = company.subscription
    {
      access: company.access?,
      blocked: company.blocked_at.present?,
      blocked_reason: company.blocked_reason,
      status: sub&.status,
      label: company.blocked_at.present? ? "Bloqueada" : sub&.label,
      cycle: sub&.cycle,
      price: sub&.price&.to_f,
      trial_ends_at: sub&.trial_ends_at,
      trial_days_left: sub&.trial_days_left,
      current_period_ends_at: sub&.current_period_ends_at,
      access_until: sub&.access_until,
      cancelable: sub&.cancelable? || false,
      card: sub&.card_last4 ? { brand: sub.card_brand, last4: sub.card_last4 } : nil,
      payment_method_registered: sub&.provider_subscription_id.present?,
      last_payment_status: sub&.last_payment_status,
      last_payment_error: sub&.last_payment_error,
      # planos com limites (23/12/2026)
      plan: sub&.plan && { key: sub.plan.key, name: sub.plan.name, sales_limit: sub.plan.sales_limit, text_limit: sub.plan.text_limit, ml_accounts_limit: sub.plan.ml_accounts_limit,
                           trial_text_limit: sub.plan.trial_text_limit },
      founder_until: sub&.founder_until,
      sales: sub && { last_month: sub.sales_last_month, over_months: sub.sales_over_months, notice: sub.sales_over_months >= 2 }
    }
  end

  def plan_payload(plan)
    return { available: false } if plan.nil?

    {
      available: plan.open_for_signup?,
      name: plan.name,
      monthly_price: plan.monthly_price&.to_f,
      annual_price: plan.annual_price&.to_f,
      annual_savings: plan.annual_savings.to_f,
      trial_days: plan.trial_days,
      key: plan.key, sales_limit: plan.sales_limit, text_limit: plan.text_limit, trial_text_limit: plan.trial_text_limit, ml_accounts_limit: plan.ml_accounts_limit
    }
  end

  # Cliente do Lunna para o painel do administrador do Lunna (sem dados de negócio da empresa).
  def admin_company_payload(company)
    owner = company.owner
    {
      id: company.id,
      name: company.name,
      document: company.document,
      document_kind: company.document && DocumentNumber.kind(company.document),
      phone: company.phone,
      created_at: company.created_at,
      owner: owner && { id: owner.id, name: owner.name, email: owner.email },
      users_count: company.users.size,
      ml_accounts_count: company.ml_accounts.size,
      blocked_at: company.blocked_at,
      subscription: subscription_payload(company).merge(notes: company.subscription&.notes, plan_id: company.subscription&.plan_id,
                                                        implementation: company.subscription&.implementation_payment_id && {
                                                          status: company.subscription.implementation_status, url: company.subscription.implementation_invoice_url }),
      ai_text_usage: Ai::TextQuota.status(company)
    }
  end

  def sync_run_payload(run)
    return nil unless run

    {
      id: run.id,
      started_at: run.started_at,
      finished_at: run.finished_at,
      ok: run.ok,
      items: run.items,
      orders: run.orders,
      detail: run.detail
    }
  end
end
