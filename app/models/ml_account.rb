class MlAccount < ApplicationRecord
  has_many :ml_full_replenishments, dependent: :delete_all
  has_many :ml_full_inbounds, dependent: :delete_all
  has_many :ml_stock_syncs, dependent: :delete_all
  STATUSES = %w[active reauth_required].freeze

  belongs_to :company
  belongs_to :connected_by_user, class_name: "User", optional: true

  has_many :ml_items
  has_many :ml_item_visits
  has_many :ml_orders
  has_many :ml_claims, dependent: :delete_all
  has_many :ml_claim_replies, dependent: :delete_all
  has_many :ml_claim_contests, dependent: :delete_all
  has_many :ml_claim_actions, dependent: :delete_all
  has_many :finance_entries, dependent: :delete_all
  has_many :ml_item_edits, dependent: :delete_all

  validates :ads_roas_target, numericality: { greater_than_or_equal_to: 1, less_than_or_equal_to: 100 }, allow_nil: true

  # ROAS Objetivo do vendedor (Configurações › Ads); nil quando desligado.
  def ads_roas_goal = ads_roas_target_enabled && ads_roas_target.present? ? ads_roas_target.to_f : nil
  has_many :ml_questions, dependent: :delete_all
  has_many :ml_conversations, dependent: :delete_all
  has_many :ml_message_sends, dependent: :delete_all
  has_many :ml_question_answers, dependent: :delete_all
  has_many :abc_suggestion_acks, dependent: :delete_all
  has_many :mp_payments, dependent: :delete_all
  has_many :mp_release_lines, dependent: :delete_all
  has_many :ml_billing_charges, dependent: :delete_all
  has_many :ml_photo_jobs, dependent: :destroy
  has_many :ml_ad_campaigns
  has_many :ml_ad_items
  has_many :ml_ad_daily_metrics
  has_many :ml_ad_decisions, dependent: :delete_all
  has_many :ml_catalog_checks, dependent: :delete_all # antes das ações (chave estrangeira)
  has_many :ml_promotions, dependent: :delete_all
  has_many :ml_promotion_offers, dependent: :delete_all
  has_many :ml_promotion_settings, dependent: :delete_all
  has_many :ml_dce_emissions, dependent: :delete_all
  # ml_promotion_drop_refs: tabela da regra anterior de Promoções (retirada em 27/12/2026); fica no banco, sem uso
  has_many :ml_promotion_drop_refs, dependent: :delete_all
  has_many :ml_promotion_actions, dependent: :delete_all
  has_many :ml_promotion_runs, dependent: :delete_all
  has_many :ml_ad_item_dailies
  has_many :ml_ad_day_syncs
  has_many :ml_sync_runs
  has_many :item_metrics
  has_many :ai_plans

  encrypts :access_token, :refresh_token

  validates :seller_id, presence: true, uniqueness: true
  validates :status, inclusion: { in: STATUSES }
  # De onde vêm custo e estoque desta conta (14/12/2026): "erp" (sincronizado do ERP) ou "lunna" (lançamentos, PEPS)
  COST_SOURCES = %w[erp lunna].freeze
  validates :cost_source, inclusion: { in: COST_SOURCES }
  def lunna_stock? = cost_source == "lunna"
  def group? = false

  # DC-e no lugar da NF-e (28/12/2026): só vendedor Pessoa Física (CPF) e PJ não contribuinte, conforme
  # developers.mercadolivre.com.br/pt_br/integracao-dce. O ML não diz se a PJ é contribuinte: CPF é PF automático; CNPJ
  # começa como contribuinte e o administrador troca em Configurações > Contas (fiscal_profile). Sem leitura, NF-e.
  FISCAL_PROFILES = %w[pf pj_nao_contribuinte pj_contribuinte].freeze
  validates :fiscal_profile, inclusion: { in: FISCAL_PROFILES }, allow_nil: true
  validate { errors.add(:fiscal_profile, "de conta CPF é sempre Pessoa Física") if doc_type == "CPF" && fiscal_profile.present? && fiscal_profile != "pf" }

  def effective_fiscal_profile
    return "pf" if doc_type == "CPF"

    self[:fiscal_profile].presence || "pj_contribuinte"
  end

  def content_declaration? = %w[pf pj_nao_contribuinte].include?(effective_fiscal_profile) && doc_type.present?
  def fiscal_document = content_declaration? ? "dce" : "nfe"
  # Formato das etiquetas de envio da conta (pdf ou zpl), o último escolhido em Vendas › Gerar etiquetas.
  def label_format = (self[:settings] || {})["label_format"].presence || "pdf"
  # Contas com DC-e: "label" (somente a etiqueta, padrão) ou "label_dce" (etiqueta e DACE), a última escolha.
  def label_content = (self[:settings] || {})["label_content"].presence || "label"

  # Configurações por conta (15/12/2026): impostos, margens, custo de Ads (Anúncios), limite de Ads e as regras de
  # Promoções. Guardadas em `settings`; o que faltar vem da empresa (padrão).
  # (27/12/2026: promo_engine, promo_allow_margin_drop, promo_margin_drop_tolerance e promo_allow_price_increase saíram com
  # a regra anterior de Promoções; o que já estava gravado em `settings` fica sem uso.)
  SETTING_FIELDS = %w[tax_pct fixed_expenses_pct min_margin_pct max_margin_pct ads_cost_days ads_daily_budget_max promo_routine_enabled promo_routine_mode
                      promo_include_catalog promo_schedule_hour promo_schedule_days
                      promo_margin_basis promo_price_target promo_allow_lightning
                      promo_limits_follow_product promo_renew_own_discount promo_max_discount_pct].freeze

  # A empresa "vista por esta conta": a mesma empresa (mesmo id, mesmas associações) com os valores da conta nas
  # configurações acima. Só leitura. `extra`: valores a experimentar (validação antes de salvar).
  def settings_company(extra = nil)
    view = Company.instantiate(company.attributes.merge((self[:settings] || {}).slice(*SETTING_FIELDS)))
    view.assign_attributes((extra || {}).to_h.stringify_keys.slice(*SETTING_FIELDS)) # pelos setters da empresa (mesma conversão)
    view.readonly!
    view
  end

  def setting(name) = settings_company.public_send(name)

  # imposto de cada conta (vendas de várias contas somadas usam o de cada uma)
  def tax_pct_by_account = { id => setting(:tax_pct).to_f }


  scope :active, -> { where(status: "active") }
end
