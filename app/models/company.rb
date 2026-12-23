class Company < ApplicationRecord
  # DECISOES §10 — id OpenRouter no formato "fornecedor/modelo" (sem espaço
  # nem barra no fornecedor; sem espaço no modelo).
  AI_MODEL_FORMAT = %r{\A(?!.*://)[^\s/]+/\S+\z} # fornecedor/modelo (aceita sufixo :online); não aceita endereço https://

  has_many :users
  has_one :subscription, dependent: :destroy
  # créditos para imagens com IA (22/12/2026)
  has_many :credit_entries, dependent: :delete_all
  has_many :credit_lots, dependent: :delete_all
  has_many :credit_purchases, dependent: :delete_all
  belongs_to :owner, class_name: "User", foreign_key: :owner_user_id, optional: true
  has_many :ml_accounts
  has_many :shopee_shops, dependent: :destroy
  has_many :ml_costs
  has_many :fixed_expenses, dependent: :delete_all
  has_many :question_templates, dependent: :delete_all
  has_many :radar_collections
  has_many :radar_searches
  has_one :olist_connection
  has_many :olist_products
  has_many :catalog_products, dependent: :destroy
  has_many :catalog_publications, dependent: :delete_all
  has_many :olist_sync_runs
  has_many :olist_changes
  has_many :olist_stock_movements

  encrypts :openrouter_api_key

  normalizes :ai_model, with: ->(value) { value.to_s.strip.presence }
  normalizes :ai_image_model, with: ->(value) { value.to_s.strip.presence }

  validates :name, presence: true
  validate :document_valid, if: -> { document.present? }
  validates :document, uniqueness: { message: "já tem uma conta no Lunna" }, allow_nil: true
  validates :phone, format: { with: /\A\d{10,11}\z/, message: "precisa ter DDD e número (10 ou 11 dígitos)" }, allow_nil: true

  normalizes :document, with: ->(value) { DocumentNumber.digits(value).presence }
  normalizes :phone, with: ->(value) { value.to_s.gsub(/\D/, "").presence }

  # Pode usar o Lunna? (assinatura em dia, em teste ou cortesia, e não bloqueada pelo administrador do Lunna.)
  # Empresa sem assinatura (não deveria acontecer depois da migração de 08/12/2026) não é barrada.
  def access?
    blocked_at.nil? && (subscription.nil? || subscription.access?)
  end
  validates :tax_pct, :min_margin_pct,
    numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 100 }
  validates :abc_cut_a, numericality: { greater_than: 0 }
  validates :abc_cut_b, numericality: { less_than_or_equal_to: 100 }
  validates :group_up_pct, numericality: { greater_than_or_equal_to: 0 }
  validates :group_down_pct, numericality: { less_than_or_equal_to: 0 }
  validates :fixed_expenses_pct, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 100 }
  validates :ai_model, format: { with: AI_MODEL_FORMAT }, length: { maximum: 120 }, allow_nil: true
  # modelo da OpenRouter que GERA imagens (Curva ABC > Gerar fotos); vazio = padrão do Ai::PhotoGenerator
  validates :ai_image_model, format: { with: AI_MODEL_FORMAT }, length: { maximum: 120 }, allow_nil: true
  validates :max_margin_pct, numericality: { greater_than: -100, less_than: 100 }, allow_nil: true
  validates :promo_routine_mode, inclusion: { in: %w[simulation apply] }
  # Alguma conta de marketplace com custo e estoque controlados no Lunna (14/12/2026; a escolha é por conta, MlAccount)
  def lunna_stock? = ml_accounts.where(cost_source: "lunna").exists?
  validates :ads_daily_budget_max, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :ads_cost_days, inclusion: { in: Painel::AdsUnitCost::DAYS_OPTIONS }
  validates :promo_schedule_hour, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 23 }
  validates :promo_margin_basis, inclusion: { in: %w[after_ads before_ads] }
  validates :promo_price_target, inclusion: { in: %w[min max] }
  validates :promo_engine, inclusion: { in: Painel::PromotionEngine::ENGINES }
  validates :promo_max_discount_pct, numericality: { greater_than: 0, less_than_or_equal_to: 95 }, allow_nil: true
  validate :promo_schedule_days_valid

  # Dias da semana da rotina de Promoções (0 = domingo … 6 = sábado); vazio = nunca roda.
  def promo_schedule_days_valid
    days = promo_schedule_days
    return if days.is_a?(Array) && days.all? { |d| d.is_a?(Integer) && d.between?(0, 6) } && days.uniq.size == days.size

    errors.add(:promo_schedule_days, "deve ser uma lista de dias da semana (0 a 6)")
  end

  # A rotina deve rodar agora (hora cheia, no horário de Brasília)?
  def promo_due?(now = Time.current.in_time_zone("America/Sao_Paulo"))
    promo_routine_enabled && now.hour == promo_schedule_hour && promo_schedule_days.include?(now.wday)
  end

  # A rotina desta conta deve rodar agora? Na hora marcada ou, se a execução de hoje não aconteceu (conta do Mercado
  # Livre sem autorização naquela hora, job parado, falha), na primeira hora cheia seguinte do mesmo dia em que der
  # (28/11/2026: a parada da sincronização pulou a rotina das 01:00 e anúncios que perderam a promoção ficaram sem ela).
  # Para depois de PROMO_CATCHUP_TRIES tentativas sem sucesso no dia.
  PROMO_CATCHUP_TRIES = 3

  # Verificação de hora em hora dos anúncios que ficaram sem promoção: só com a rotina ligada em aplicação real e nos
  # dias escolhidos (em simulação nada é aplicado sozinho).
  def promo_lost_check?(now = Time.current.in_time_zone("America/Sao_Paulo"))
    promo_routine_enabled && promo_routine_mode == "apply" && promo_schedule_days.include?(now.wday)
  end
  def promo_due_for?(account, now = Time.current.in_time_zone("America/Sao_Paulo"))
    return false unless promo_routine_enabled && promo_schedule_days.include?(now.wday) && now.hour >= promo_schedule_hour

    since = now.beginning_of_day.change(hour: promo_schedule_hour)
    runs = account.ml_promotion_runs.where(trigger: "agendada").where(started_at: since..)
    return false if runs.where(status: "done").exists? || runs.where(status: "running", started_at: (now - 1.hour)..).exists?

    runs.count < PROMO_CATCHUP_TRIES
  end
  validate :max_margin_above_min
  validate :abc_cut_a_below_abc_cut_b

  # IA única do Lunna (10/12/2026): a chave e os modelos são da plataforma (Painel do Lunna), não da empresa.
  # As colunas openrouter_api_key/ai_model/ai_image_model ficam sem uso (não apagadas).
  def ai_configured? = Ai::Platform.configured?

  private

  def document_valid
    errors.add(:document, "(CPF/CNPJ) inválido") unless DocumentNumber.valid?(document)
  end

  def abc_cut_a_below_abc_cut_b
    return if abc_cut_a.blank? || abc_cut_b.blank?

    errors.add(:abc_cut_a, "deve ser menor que abc_cut_b") if abc_cut_a >= abc_cut_b
  end

  def max_margin_above_min
    return if max_margin_pct.nil? || min_margin_pct.nil? || max_margin_pct >= min_margin_pct

    errors.add(:max_margin_pct, "precisa ser maior ou igual à margem mínima")
  end
end
