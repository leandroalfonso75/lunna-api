# Configurações por conta de canal de venda (15/12/2026, pedido do dono): impostos e margens (Empresa) e as guias
# Anúncios, Ads e Promoções passam a valer por conta. Os valores atuais da empresa são copiados para cada conta, sem
# perder nada; as colunas da empresa continuam e servem de padrão para conta nova (e para o que faltar na conta).
class AddSettingsToMlAccounts < ActiveRecord::Migration[8.1]
  FIELDS = %w[tax_pct fixed_expenses_pct min_margin_pct max_margin_pct ads_cost_days ads_daily_budget_max promo_routine_enabled promo_routine_mode
              promo_allow_margin_drop promo_margin_drop_tolerance promo_include_catalog promo_schedule_hour promo_schedule_days
              promo_margin_basis promo_price_target promo_allow_price_increase promo_allow_lightning promo_engine
              promo_limits_follow_product promo_renew_own_discount promo_max_discount_pct].freeze

  def up
    add_column :ml_accounts, :settings, :jsonb, default: {}, null: false

    select_all("SELECT id, #{FIELDS.join(', ')} FROM companies").each do |c|
      values = FIELDS.to_h do |f|
        v = c[f]
        v = JSON.parse(v) if f == "promo_schedule_days" && v.is_a?(String)
        v = v.to_f if v.is_a?(BigDecimal) || (v.is_a?(String) && v.match?(/\A-?\d+(\.\d+)?\z/) && f.end_with?("_pct", "_max", "_tolerance"))
        [ f, v ]
      end
      execute(ActiveRecord::Base.sanitize_sql([ "UPDATE ml_accounts SET settings = ?::jsonb WHERE company_id = ?", values.to_json, c["id"] ]))
    end
  end

  def down
    remove_column :ml_accounts, :settings
  end
end
