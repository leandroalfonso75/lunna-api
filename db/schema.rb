# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_28_170000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "abc_suggestion_acks", force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.string "item_id", null: false
    t.string "key", null: false
    t.string "kind", null: false
    t.datetime "until_at", null: false
    t.uuid "user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ml_account_id", "item_id", "key"], name: "index_abc_suggestion_acks_on_ml_account_id_and_item_id_and_key", unique: true
  end

  create_table "account_deletions", force: :cascade do |t|
    t.uuid "company_id", null: false
    t.string "company_name", null: false
    t.string "document"
    t.string "owner_email"
    t.string "subscription_status"
    t.integer "users_count"
    t.datetime "deleted_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "deleted_by_email"
    t.boolean "deleted_by_platform", default: false, null: false
    t.index ["document"], name: "index_account_deletions_on_document"
  end

  create_table "ai_plans", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.string "item_id", null: false
    t.string "status", default: "pending", null: false
    t.text "text", default: "", null: false
    t.string "error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ml_account_id", "item_id"], name: "index_ai_plans_on_ml_account_id_and_item_id", unique: true
  end

  create_table "ai_usages", force: :cascade do |t|
    t.uuid "company_id"
    t.string "feature", null: false
    t.string "model", null: false
    t.integer "prompt_tokens"
    t.integer "completion_tokens"
    t.decimal "cost_usd", precision: 12, scale: 6
    t.boolean "ok", default: true, null: false
    t.datetime "created_at", null: false
    t.index ["company_id", "created_at"], name: "index_ai_usages_on_company_id_and_created_at"
    t.index ["company_id"], name: "index_ai_usages_on_company_id"
  end

  create_table "billing_events", force: :cascade do |t|
    t.string "provider", default: "asaas", null: false
    t.string "provider_event_id", null: false
    t.string "event", null: false
    t.jsonb "payload", default: {}, null: false
    t.uuid "subscription_id"
    t.datetime "processed_at"
    t.string "error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["provider", "provider_event_id"], name: "index_billing_events_on_provider_and_provider_event_id", unique: true
  end

  create_table "catalog_image_generations", force: :cascade do |t|
    t.uuid "company_id", null: false
    t.uuid "user_id"
    t.bigint "catalog_product_id"
    t.bigint "asset_id"
    t.string "variation_key"
    t.string "purpose", null: false
    t.string "scene"
    t.string "model", null: false
    t.string "key_source", null: false
    t.string "status", null: false
    t.integer "attempt", default: 1, null: false
    t.decimal "cost_usd", precision: 12, scale: 6
    t.string "error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["catalog_product_id"], name: "index_catalog_image_generations_on_catalog_product_id"
    t.index ["company_id", "created_at"], name: "index_catalog_image_generations_on_company_id_and_created_at"
    t.index ["company_id"], name: "index_catalog_image_generations_on_company_id"
    t.index ["user_id"], name: "index_catalog_image_generations_on_user_id"
  end

  create_table "catalog_product_assets", force: :cascade do |t|
    t.bigint "catalog_product_id", null: false
    t.string "kind", default: "referencia", null: false
    t.string "variation_key"
    t.integer "position", default: 0, null: false
    t.string "name"
    t.string "mime", null: false
    t.binary "data", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "source_url"
    t.string "origin"
    t.string "review_status"
    t.string "scene"
    t.jsonb "check", default: {}, null: false
    t.bigint "source_asset_id"
    t.index ["catalog_product_id"], name: "index_catalog_product_assets_on_catalog_product_id"
  end

  create_table "catalog_products", force: :cascade do |t|
    t.uuid "company_id", null: false
    t.uuid "created_by_id"
    t.string "kind", default: "simple", null: false
    t.string "status", default: "rascunho", null: false
    t.string "name"
    t.string "sku"
    t.string "gtin"
    t.string "unit", default: "UN", null: false
    t.decimal "price", precision: 14, scale: 2
    t.decimal "cost_price", precision: 14, scale: 2
    t.decimal "weight_net", precision: 10, scale: 3
    t.decimal "weight_gross", precision: 10, scale: 3
    t.integer "package_width"
    t.integer "package_height"
    t.integer "package_length"
    t.string "package_source"
    t.boolean "stock_control", default: true, null: false
    t.decimal "initial_stock", precision: 14, scale: 3
    t.decimal "min_stock", precision: 14, scale: 3
    t.decimal "max_stock", precision: 14, scale: 3
    t.string "location"
    t.integer "preparation_days"
    t.string "ncm"
    t.string "cest"
    t.integer "icms_origin"
    t.string "sped_item_type"
    t.string "brand"
    t.string "line"
    t.string "model"
    t.string "category"
    t.string "condition", default: "novo", null: false
    t.string "sale_format", default: "unidade", null: false
    t.jsonb "titles", default: [], null: false
    t.text "description"
    t.jsonb "technical_sheet", default: [], null: false
    t.string "keywords"
    t.string "seo_title"
    t.text "seo_description"
    t.string "video_url"
    t.string "warranty"
    t.string "supplier"
    t.jsonb "regulatory", default: {}, null: false
    t.text "notes"
    t.jsonb "references", default: {}, null: false
    t.boolean "no_reference_skus", default: false, null: false
    t.jsonb "kit_components", default: [], null: false
    t.jsonb "variation_axes", default: [], null: false
    t.jsonb "variations", default: [], null: false
    t.jsonb "common_components", default: [], null: false
    t.jsonb "ai_suggestions", default: {}, null: false
    t.jsonb "ai_review", default: [], null: false
    t.datetime "ai_generated_at"
    t.string "ai_error"
    t.jsonb "erp_exports", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "use_component_references", default: false, null: false
    t.boolean "kit_with_variations", default: false, null: false
    t.string "kit_simple_sku"
    t.decimal "kit_simple_quantity", precision: 10, scale: 3, default: "1.0", null: false
    t.string "kit_parent_sku"
    t.decimal "kit_parent_quantity", precision: 10, scale: 3, default: "1.0", null: false
    t.boolean "use_component_photos", default: false, null: false
    t.string "source", default: "lunna", null: false
    t.string "erp_key"
    t.bigint "erp_id"
    t.datetime "erp_synced_at"
    t.jsonb "erp_payload", default: {}, null: false
    t.jsonb "erp_warnings", default: [], null: false
    t.jsonb "local_overrides", default: {}, null: false
    t.jsonb "images_job", default: {}, null: false
    t.boolean "stock_unified", default: false, null: false
    t.string "stock_unified_source"
    t.text "images_guidance"
    t.jsonb "keyword_research", default: {}, null: false
    t.jsonb "images_plan", default: {}, null: false
    t.integer "reference_variations", default: 0, null: false
    t.index ["company_id", "created_at"], name: "index_catalog_products_on_company_id_and_created_at"
    t.index ["company_id", "erp_key", "erp_id"], name: "index_catalog_products_on_erp", unique: true, where: "(erp_id IS NOT NULL)"
    t.index ["company_id"], name: "index_catalog_products_on_company_id"
    t.index ["created_by_id"], name: "index_catalog_products_on_created_by_id"
  end

  create_table "catalog_publications", force: :cascade do |t|
    t.uuid "company_id", null: false
    t.bigint "catalog_product_id", null: false
    t.string "channel", default: "mercado_livre", null: false
    t.uuid "ml_account_id"
    t.string "status", default: "rascunho", null: false
    t.jsonb "data", default: {}, null: false
    t.jsonb "results", default: {}, null: false
    t.uuid "created_by_id"
    t.uuid "published_by_id"
    t.datetime "published_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["catalog_product_id", "channel"], name: "index_catalog_publications_on_catalog_product_id_and_channel"
    t.index ["company_id"], name: "index_catalog_publications_on_company_id"
  end

  create_table "companies", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "name", null: false
    t.decimal "tax_pct", precision: 6, scale: 2, default: "11.3", null: false
    t.decimal "min_margin_pct", precision: 6, scale: 2, default: "9.0", null: false
    t.decimal "abc_cut_a", precision: 6, scale: 2, default: "80.0", null: false
    t.decimal "abc_cut_b", precision: 6, scale: 2, default: "95.0", null: false
    t.decimal "group_up_pct", precision: 6, scale: 2, default: "10.0", null: false
    t.decimal "group_down_pct", precision: 6, scale: 2, default: "-15.0", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "openrouter_api_key"
    t.string "ai_model"
    t.decimal "fixed_expenses_pct", precision: 6, scale: 2, default: "3.0", null: false
    t.decimal "max_margin_pct", precision: 6, scale: 2
    t.boolean "promo_routine_enabled", default: false, null: false
    t.string "promo_routine_mode", default: "simulation", null: false
    t.boolean "promo_allow_margin_drop", default: false, null: false
    t.decimal "promo_margin_drop_tolerance", precision: 5, scale: 2
    t.boolean "promo_include_catalog", default: false, null: false
    t.integer "promo_schedule_hour", default: 3, null: false
    t.jsonb "promo_schedule_days", default: [0, 1, 2, 3, 4, 5, 6], null: false
    t.string "promo_margin_basis", default: "after_ads", null: false
    t.string "promo_price_target", default: "min", null: false
    t.boolean "promo_allow_price_increase", default: false, null: false
    t.boolean "promo_allow_lightning", default: false, null: false
    t.integer "ads_cost_days", default: 15, null: false
    t.decimal "ads_daily_budget_max", precision: 12, scale: 2
    t.string "ai_image_model", default: "google/gemini-2.5-flash-image"
    t.string "catalog_image_model"
    t.string "catalog_image_check_model"
    t.string "image_key_source", default: "platform", null: false
    t.integer "image_daily_limit", default: 60, null: false
    t.string "document"
    t.string "phone"
    t.uuid "owner_user_id"
    t.datetime "blocked_at"
    t.string "blocked_reason"
    t.string "promo_engine", default: "atual", null: false
    t.boolean "promo_limits_follow_product", default: true, null: false
    t.boolean "promo_renew_own_discount", default: true, null: false
    t.decimal "promo_max_discount_pct", precision: 5, scale: 2
    t.boolean "images_free", default: false, null: false
    t.index ["document"], name: "index_companies_on_document", unique: true, where: "(document IS NOT NULL)"
  end

  create_table "credit_entries", force: :cascade do |t|
    t.uuid "company_id", null: false
    t.string "kind", null: false
    t.integer "credits", null: false
    t.jsonb "lots", default: [], null: false
    t.string "description"
    t.string "ref_type"
    t.string "ref_id"
    t.bigint "refund_of_id"
    t.uuid "user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "created_at"], name: "index_credit_entries_on_company_id_and_created_at"
    t.index ["company_id"], name: "index_credit_entries_on_company_id"
    t.index ["user_id"], name: "index_credit_entries_on_user_id"
  end

  create_table "credit_lots", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "company_id", null: false
    t.string "source", null: false
    t.integer "credits", null: false
    t.integer "remaining", null: false
    t.datetime "expires_at", null: false
    t.uuid "credit_purchase_id"
    t.string "reference"
    t.string "note"
    t.uuid "created_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "expires_at"], name: "index_credit_lots_on_company_id_and_expires_at"
    t.index ["company_id", "reference"], name: "index_credit_lots_on_company_id_and_reference", unique: true, where: "(reference IS NOT NULL)"
    t.index ["company_id"], name: "index_credit_lots_on_company_id"
    t.index ["created_by_id"], name: "index_credit_lots_on_created_by_id"
    t.index ["credit_purchase_id"], name: "index_credit_lots_on_credit_purchase_id"
  end

  create_table "credit_purchases", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "company_id", null: false
    t.uuid "user_id"
    t.integer "credits", null: false
    t.decimal "amount", precision: 10, scale: 2, null: false
    t.string "billing_type", null: false
    t.string "status", default: "pendente", null: false
    t.string "provider_payment_id"
    t.string "invoice_url"
    t.text "pix_payload"
    t.text "pix_image"
    t.datetime "pix_expires_at"
    t.date "due_date"
    t.datetime "paid_at"
    t.string "last_status"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id"], name: "index_credit_purchases_on_company_id"
    t.index ["provider_payment_id"], name: "index_credit_purchases_on_provider_payment_id", unique: true, where: "(provider_payment_id IS NOT NULL)"
    t.index ["user_id"], name: "index_credit_purchases_on_user_id"
  end

  create_table "erp_invoices", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "company_id", null: false
    t.uuid "ml_account_id", null: false
    t.uuid "user_id"
    t.bigint "order_id", null: false
    t.string "status", default: "processando", null: false
    t.string "value_mode", default: "venda", null: false
    t.decimal "amount", precision: 12, scale: 2
    t.jsonb "items", default: [], null: false
    t.bigint "nature_id"
    t.string "nature_name"
    t.bigint "erp_order_id"
    t.string "erp_order_number"
    t.bigint "invoice_id"
    t.integer "number"
    t.integer "serie"
    t.string "access_key"
    t.string "sefaz_status"
    t.string "link"
    t.text "error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.jsonb "order_ids", default: [], null: false
    t.index ["company_id"], name: "index_erp_invoices_on_company_id"
    t.index ["ml_account_id", "order_id"], name: "index_erp_invoices_on_ml_account_id_and_order_id"
    t.index ["ml_account_id"], name: "index_erp_invoices_on_ml_account_id"
    t.index ["order_ids"], name: "index_erp_invoices_on_order_ids", using: :gin
    t.index ["user_id"], name: "index_erp_invoices_on_user_id"
  end

  create_table "finance_entries", force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.uuid "user_id"
    t.string "entry_type", null: false
    t.date "date", null: false
    t.string "category", null: false
    t.string "description", null: false
    t.decimal "amount", precision: 12, scale: 2, null: false
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ml_account_id", "date"], name: "index_finance_entries_on_ml_account_id_and_date"
    t.index ["ml_account_id"], name: "index_finance_entries_on_ml_account_id"
    t.index ["user_id"], name: "index_finance_entries_on_user_id"
  end

  create_table "fixed_expenses", force: :cascade do |t|
    t.uuid "company_id", null: false
    t.uuid "user_id"
    t.date "month", null: false
    t.string "category", null: false
    t.string "description"
    t.decimal "amount", precision: 12, scale: 2, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "month"], name: "index_fixed_expenses_on_company_id_and_month"
    t.index ["company_id"], name: "index_fixed_expenses_on_company_id"
    t.index ["user_id"], name: "index_fixed_expenses_on_user_id"
  end

  create_table "item_metrics", primary_key: "item_id", id: :string, force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.string "title", collation: "pt-BR-x-icu"
    t.string "status"
    t.string "sku"
    t.string "listing_type"
    t.boolean "full"
    t.boolean "free_shipping"
    t.boolean "catalog"
    t.integer "variations"
    t.decimal "price", precision: 12, scale: 2
    t.decimal "original_price", precision: 12, scale: 2
    t.integer "stock"
    t.integer "quality_score"
    t.integer "visits_7d", default: 0, null: false
    t.integer "prev_visits_7d", default: 0, null: false
    t.integer "visits_30d", default: 0, null: false
    t.integer "prev_visits_30d", default: 0, null: false
    t.integer "units_today", default: 0, null: false
    t.integer "units_7d", default: 0, null: false
    t.integer "prev_units_7d", default: 0, null: false
    t.integer "units_30d", default: 0, null: false
    t.integer "prev_units_30d", default: 0, null: false
    t.decimal "revenue_7d", precision: 12, scale: 2, default: "0.0", null: false
    t.decimal "prev_revenue_7d", precision: 12, scale: 2, default: "0.0", null: false
    t.decimal "revenue_30d", precision: 12, scale: 2, default: "0.0", null: false
    t.decimal "prev_revenue_30d", precision: 12, scale: 2, default: "0.0", null: false
    t.decimal "net_after_fee_7d", precision: 12, scale: 2, default: "0.0", null: false
    t.decimal "fees_30d", precision: 12, scale: 2, default: "0.0", null: false
    t.decimal "conversion_7d", precision: 8, scale: 2
    t.decimal "prev_conversion_7d", precision: 8, scale: 2
    t.decimal "conversion_30d", precision: 8, scale: 2
    t.decimal "prev_conversion_30d", precision: 8, scale: 2
    t.integer "units_delta"
    t.decimal "coverage_days", precision: 10, scale: 1
    t.decimal "coverage_30d", precision: 10, scale: 1
    t.datetime "computed_at"
    t.index ["ml_account_id", "revenue_30d"], name: "index_item_metrics_on_ml_account_id_and_revenue_30d"
    t.index ["ml_account_id", "status"], name: "index_item_metrics_on_ml_account_id_and_status"
    t.index ["ml_account_id", "units_7d"], name: "index_item_metrics_on_ml_account_id_and_units_7d"
    t.index ["ml_account_id"], name: "index_item_metrics_on_ml_account_id"
  end

  create_table "ml_accounts", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "company_id", null: false
    t.bigint "seller_id", null: false
    t.string "nickname"
    t.text "access_token"
    t.text "refresh_token"
    t.datetime "expires_at"
    t.string "scope"
    t.string "status", default: "active", null: false
    t.text "last_error"
    t.datetime "orders_backfilled_at"
    t.datetime "visits_synced_at"
    t.uuid "connected_by_user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "ads_synced_at"
    t.bigint "ads_advertiser_id"
    t.datetime "ads_recent_synced_at"
    t.datetime "promotions_synced_at"
    t.datetime "claims_listed_at"
    t.datetime "claims_full_listed_at"
    t.datetime "billing_synced_at"
    t.datetime "mp_payments_synced_at"
    t.datetime "mp_releases_synced_at"
    t.datetime "questions_synced_at"
    t.boolean "ads_roas_target_enabled", default: false, null: false
    t.decimal "ads_roas_target", precision: 6, scale: 2
    t.jsonb "return_invoice_months", default: [], null: false
    t.datetime "full_replenishment_synced_at"
    t.integer "auth_retry_count", default: 0, null: false
    t.datetime "auth_retry_at"
    t.string "cost_source", default: "erp", null: false
    t.jsonb "settings", default: {}, null: false
    t.boolean "stock_sync_enabled", default: false, null: false
    t.boolean "stock_sync_erp", default: false, null: false
    t.boolean "stock_sync_reactivate", default: false, null: false
    t.string "doc_type"
    t.string "fiscal_profile"
    t.boolean "state_tax_id_present"
    t.index ["company_id"], name: "index_ml_accounts_on_company_id"
    t.index ["connected_by_user_id"], name: "index_ml_accounts_on_connected_by_user_id"
    t.index ["seller_id"], name: "index_ml_accounts_on_seller_id", unique: true
  end

  create_table "ml_ad_campaigns", primary_key: ["ml_account_id", "campaign_id"], force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.bigint "campaign_id", null: false
    t.string "name"
    t.string "status"
    t.string "strategy"
    t.string "channel"
    t.decimal "acos_target", precision: 8, scale: 2
    t.decimal "roas_target", precision: 8, scale: 2
    t.decimal "budget", precision: 12, scale: 2
    t.decimal "daily_budget", precision: 12, scale: 2
    t.boolean "automatic_budget"
    t.datetime "date_created"
    t.datetime "last_updated"
    t.datetime "synced_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.jsonb "auction", default: {}, null: false
    t.datetime "auction_synced_at"
  end

  create_table "ml_ad_daily_metrics", force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.bigint "campaign_id", null: false
    t.date "date", null: false
    t.integer "clicks", default: 0, null: false
    t.bigint "prints", default: 0, null: false
    t.decimal "cost", precision: 12, scale: 2, default: "0.0", null: false
    t.decimal "direct_amount", precision: 12, scale: 2, default: "0.0", null: false
    t.decimal "indirect_amount", precision: 12, scale: 2, default: "0.0", null: false
    t.decimal "total_amount", precision: 12, scale: 2, default: "0.0", null: false
    t.integer "direct_units", default: 0, null: false
    t.integer "indirect_units", default: 0, null: false
    t.integer "units", default: 0, null: false
    t.integer "organic_units", default: 0, null: false
    t.decimal "organic_amount", precision: 12, scale: 2, default: "0.0", null: false
    t.index ["ml_account_id", "campaign_id", "date"], name: "index_ml_ad_daily_unique", unique: true
  end

  create_table "ml_ad_day_syncs", force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.date "date", null: false
    t.datetime "fetched_at", null: false
    t.index ["ml_account_id", "date"], name: "index_ml_ad_day_syncs_unique", unique: true
  end

  create_table "ml_ad_decisions", force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.string "key", null: false
    t.string "signal", null: false
    t.string "klass", null: false
    t.string "title"
    t.text "action"
    t.decimal "value", precision: 12, scale: 2
    t.string "status", null: false
    t.jsonb "before", default: {}, null: false
    t.uuid "user_id"
    t.datetime "decided_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "review_at"
    t.datetime "archived_at"
    t.jsonb "follow_ups", default: [], null: false
    t.index ["ml_account_id", "key", "signal", "decided_at"], name: "idx_on_ml_account_id_key_signal_decided_at_1d40952a75"
    t.index ["ml_account_id"], name: "index_ml_ad_decisions_on_ml_account_id"
    t.index ["user_id"], name: "index_ml_ad_decisions_on_user_id"
  end

  create_table "ml_ad_item_dailies", force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.string "item_id", null: false
    t.date "date", null: false
    t.bigint "campaign_id"
    t.decimal "cost", precision: 12, scale: 2, default: "0.0", null: false
    t.integer "clicks", default: 0, null: false
    t.bigint "prints", default: 0, null: false
    t.decimal "total_amount", precision: 12, scale: 2, default: "0.0", null: false
    t.integer "units", default: 0, null: false
    t.index ["ml_account_id", "date"], name: "index_ml_ad_item_dailies_on_ml_account_id_and_date"
    t.index ["ml_account_id", "item_id", "date"], name: "index_ml_ad_item_dailies_unique", unique: true
  end

  create_table "ml_ad_items", primary_key: ["ml_account_id", "item_id"], force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.string "item_id", null: false
    t.bigint "campaign_id"
    t.bigint "ad_group_id"
    t.string "title"
    t.string "status"
    t.decimal "price", precision: 12, scale: 2
    t.string "thumbnail"
    t.string "permalink"
    t.string "listing_type_id"
    t.string "logistic_type"
    t.boolean "catalog_listing"
    t.boolean "buy_box_winner"
    t.boolean "recommended"
    t.boolean "has_discount"
    t.string "condition"
    t.datetime "date_created"
    t.jsonb "metrics", default: {}, null: false
    t.datetime "synced_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "family_id"
    t.string "family_name"
    t.string "image_quality"
    t.string "domain_id"
    t.index ["ml_account_id", "campaign_id"], name: "index_ml_ad_items_on_ml_account_id_and_campaign_id"
    t.index ["ml_account_id", "family_id"], name: "index_ml_ad_items_on_ml_account_id_and_family_id"
  end

  create_table "ml_billing_charges", force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.bigint "detail_id", null: false
    t.string "period_key", null: false
    t.string "detail_type"
    t.string "detail_sub_type"
    t.string "transaction_detail"
    t.decimal "amount", precision: 12, scale: 2
    t.string "currency_id"
    t.bigint "order_id"
    t.bigint "shipment_id"
    t.string "item_id"
    t.datetime "charged_at"
    t.jsonb "raw", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ml_account_id", "detail_id"], name: "index_ml_billing_charges_on_ml_account_id_and_detail_id", unique: true
    t.index ["ml_account_id", "order_id"], name: "index_ml_billing_charges_on_ml_account_id_and_order_id"
    t.index ["ml_account_id", "shipment_id"], name: "index_ml_billing_charges_on_ml_account_id_and_shipment_id"
    t.index ["ml_account_id"], name: "index_ml_billing_charges_on_ml_account_id"
  end

  create_table "ml_catalog_checks", force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.string "item_id", null: false
    t.bigint "action_id"
    t.string "status", default: "aguardando", null: false
    t.integer "attempts", default: 0, null: false
    t.string "ml_status"
    t.string "message"
    t.datetime "check_at"
    t.datetime "checked_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["action_id"], name: "index_ml_catalog_checks_on_action_id"
    t.index ["ml_account_id", "status"], name: "index_ml_catalog_checks_on_ml_account_id_and_status"
    t.index ["ml_account_id"], name: "index_ml_catalog_checks_on_ml_account_id"
  end

  create_table "ml_claim_actions", force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.bigint "claim_id", null: false
    t.uuid "user_id"
    t.string "action", null: false
    t.jsonb "params", default: {}, null: false
    t.string "status", default: "pending", null: false
    t.string "error"
    t.jsonb "response", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ml_account_id", "claim_id"], name: "index_ml_claim_actions_on_ml_account_id_and_claim_id"
    t.index ["ml_account_id"], name: "index_ml_claim_actions_on_ml_account_id"
    t.index ["user_id"], name: "index_ml_claim_actions_on_user_id"
  end

  create_table "ml_claim_contests", force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.bigint "claim_id", null: false
    t.uuid "user_id"
    t.string "status", default: "pendente", null: false
    t.text "text"
    t.datetime "contested_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "ai_text"
    t.jsonb "ai_notes", default: {}, null: false
    t.datetime "ai_generated_at"
    t.string "ai_error"
    t.index ["ml_account_id", "claim_id"], name: "index_ml_claim_contests_on_ml_account_id_and_claim_id", unique: true
    t.index ["ml_account_id"], name: "index_ml_claim_contests_on_ml_account_id"
    t.index ["user_id"], name: "index_ml_claim_contests_on_user_id"
  end

  create_table "ml_claim_replies", force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.bigint "claim_id", null: false
    t.uuid "user_id"
    t.string "receiver_role", null: false
    t.text "message", null: false
    t.string "status", default: "pending", null: false
    t.string "error"
    t.jsonb "response", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ml_account_id", "claim_id"], name: "index_ml_claim_replies_on_ml_account_id_and_claim_id"
    t.index ["ml_account_id"], name: "index_ml_claim_replies_on_ml_account_id"
    t.index ["user_id"], name: "index_ml_claim_replies_on_user_id"
  end

  create_table "ml_claims", force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.bigint "claim_id", null: false
    t.bigint "parent_id"
    t.string "resource"
    t.bigint "resource_id"
    t.bigint "order_id"
    t.string "claim_type"
    t.string "stage"
    t.string "status"
    t.string "reason_id"
    t.string "reason_name"
    t.string "reason_detail"
    t.string "reason_flow"
    t.boolean "fulfilled"
    t.string "quantity_type"
    t.integer "claimed_quantity"
    t.string "site_id"
    t.datetime "date_created"
    t.datetime "last_updated"
    t.jsonb "players", default: [], null: false
    t.jsonb "resolution"
    t.jsonb "related_entities", default: [], null: false
    t.string "detail_title"
    t.text "detail_description"
    t.string "detail_problem"
    t.string "action_responsible"
    t.datetime "due_date"
    t.boolean "affects_reputation"
    t.boolean "has_incentive"
    t.jsonb "raw", default: {}, null: false
    t.jsonb "detail", default: {}, null: false
    t.jsonb "messages", default: [], null: false
    t.jsonb "status_history", default: [], null: false
    t.jsonb "actions_history", default: [], null: false
    t.jsonb "expected_resolutions", default: [], null: false
    t.jsonb "evidences", default: [], null: false
    t.jsonb "changes_log", default: [], null: false
    t.jsonb "reputation", default: {}, null: false
    t.jsonb "devolution"
    t.jsonb "reason", default: {}, null: false
    t.jsonb "detail_errors", default: {}, null: false
    t.datetime "listed_at"
    t.datetime "details_synced_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "reputation_status"
    t.jsonb "return_shipping"
    t.decimal "return_cost", precision: 12, scale: 2
    t.datetime "return_cost_at"
    t.jsonb "return_invoice"
    t.datetime "return_invoice_checked_at"
    t.datetime "return_invoice_declared_at"
    t.uuid "return_invoice_declared_by_id"
    t.datetime "return_invoice_confirmed_check_at"
    t.datetime "attended_at"
    t.datetime "return_invoice_watch_at"
    t.index ["ml_account_id", "claim_id"], name: "index_ml_claims_on_ml_account_id_and_claim_id", unique: true
    t.index ["ml_account_id", "date_created"], name: "index_ml_claims_on_ml_account_id_and_date_created"
    t.index ["ml_account_id", "status"], name: "index_ml_claims_on_ml_account_id_and_status"
    t.index ["ml_account_id"], name: "index_ml_claims_on_ml_account_id"
    t.index ["order_id"], name: "index_ml_claims_on_order_id"
  end

  create_table "ml_conversations", force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.bigint "pack_id", null: false
    t.bigint "buyer_id"
    t.string "status"
    t.string "substatus"
    t.jsonb "claim_ids", default: [], null: false
    t.jsonb "messages", default: [], null: false
    t.integer "messages_count", default: 0, null: false
    t.integer "unread_count", default: 0, null: false
    t.datetime "last_message_at"
    t.string "last_from"
    t.integer "seller_max_length"
    t.datetime "checked_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "hidden_at"
    t.string "conversation_path"
    t.bigint "agent_id"
    t.index ["ml_account_id", "last_message_at"], name: "index_ml_conversations_on_ml_account_id_and_last_message_at"
    t.index ["ml_account_id", "pack_id"], name: "index_ml_conversations_on_ml_account_id_and_pack_id", unique: true
  end

  create_table "ml_costs", force: :cascade do |t|
    t.uuid "company_id", null: false
    t.string "sku", null: false
    t.decimal "cost", precision: 12, scale: 2
    t.decimal "extra", precision: 12, scale: 2, default: "0.0", null: false
    t.string "source"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "sku"], name: "index_ml_costs_on_company_id_and_sku", unique: true
    t.index ["company_id"], name: "index_ml_costs_on_company_id"
  end

  create_table "ml_dce_emissions", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "company_id", null: false
    t.uuid "ml_account_id", null: false
    t.uuid "user_id"
    t.bigint "order_id", null: false
    t.bigint "shipping_id", null: false
    t.bigint "pack_id"
    t.jsonb "order_ids", default: [], null: false
    t.string "status", default: "processando", null: false
    t.string "coverage_id"
    t.string "ml_status"
    t.string "dce_key"
    t.jsonb "documents", default: [], null: false
    t.text "error"
    t.integer "checks", default: 0, null: false
    t.datetime "requested_at"
    t.datetime "emitted_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id"], name: "index_ml_dce_emissions_on_company_id"
    t.index ["ml_account_id", "shipping_id"], name: "index_ml_dce_emissions_one_active_per_shipment", unique: true, where: "((status)::text = ANY ((ARRAY['processando'::character varying, 'emitida'::character varying])::text[]))"
    t.index ["ml_account_id"], name: "index_ml_dce_emissions_on_ml_account_id"
    t.index ["order_ids"], name: "index_ml_dce_emissions_on_order_ids", using: :gin
    t.index ["user_id"], name: "index_ml_dce_emissions_on_user_id"
  end

  create_table "ml_full_inbounds", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.uuid "user_id"
    t.string "reference"
    t.string "status", default: "a_caminho", null: false
    t.datetime "sent_at", null: false
    t.date "expected_at"
    t.jsonb "lines", default: [], null: false
    t.datetime "checked_at"
    t.datetime "closed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ml_account_id", "status"], name: "index_ml_full_inbounds_on_ml_account_id_and_status"
    t.index ["ml_account_id"], name: "index_ml_full_inbounds_on_ml_account_id"
    t.index ["user_id"], name: "index_ml_full_inbounds_on_user_id"
  end

  create_table "ml_full_replenishments", force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.string "user_product_id", null: false
    t.string "inventory_id"
    t.string "seller_sku"
    t.jsonb "tags", default: [], null: false
    t.integer "total_stock"
    t.string "shipping_urgency"
    t.integer "minimum_distributable_stock"
    t.integer "units_30d"
    t.decimal "gmv_30d", precision: 14, scale: 2
    t.jsonb "sales_history", default: [], null: false
    t.string "recommendation_type"
    t.integer "suggested_quantity"
    t.string "replenishment_deadline"
    t.integer "replenishment_frequency"
    t.jsonb "benefits", default: [], null: false
    t.datetime "synced_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "item_id"
    t.string "variation_label"
    t.string "source", default: "ml", null: false
    t.index ["ml_account_id", "seller_sku"], name: "index_ml_full_replenishments_on_ml_account_id_and_seller_sku"
    t.index ["ml_account_id", "user_product_id"], name: "idx_on_ml_account_id_user_product_id_faa63bdb73", unique: true
    t.index ["ml_account_id"], name: "index_ml_full_replenishments_on_ml_account_id"
  end

  create_table "ml_full_stocks", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.string "inventory_id", null: false
    t.integer "available_units", default: 0, null: false
    t.integer "not_available_units", default: 0, null: false
    t.integer "total_units", default: 0, null: false
    t.jsonb "not_available_detail", default: [], null: false
    t.datetime "synced_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ml_account_id", "inventory_id"], name: "index_ml_full_stocks_on_ml_account_id_and_inventory_id", unique: true
  end

  create_table "ml_generated_photos", force: :cascade do |t|
    t.bigint "ml_photo_job_id", null: false
    t.string "kind", default: "gerada", null: false
    t.integer "position", default: 0, null: false
    t.string "mime", null: false
    t.binary "data", null: false
    t.boolean "approved", default: false, null: false
    t.string "ml_picture_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.decimal "cost_usd", precision: 10, scale: 6
    t.string "model"
    t.datetime "rejected_at"
    t.jsonb "check", default: {}, null: false
    t.integer "attempts", default: 1, null: false
    t.index ["ml_photo_job_id"], name: "index_ml_generated_photos_on_ml_photo_job_id"
  end

  create_table "ml_item_edits", force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.string "item_id", null: false
    t.uuid "user_id"
    t.string "kind", null: false
    t.jsonb "before", default: {}, null: false
    t.jsonb "after", default: {}, null: false
    t.boolean "ok", default: false, null: false
    t.string "error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ml_account_id", "item_id"], name: "index_ml_item_edits_on_ml_account_id_and_item_id"
  end

  create_table "ml_item_visits", primary_key: ["item_id", "day"], force: :cascade do |t|
    t.string "item_id", null: false
    t.uuid "ml_account_id", null: false
    t.date "day", null: false
    t.integer "visits", null: false
    t.index ["ml_account_id", "day"], name: "index_ml_item_visits_on_ml_account_id_and_day"
    t.index ["ml_account_id"], name: "index_ml_item_visits_on_ml_account_id"
  end

  create_table "ml_items", primary_key: "item_id", id: :string, force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.bigint "seller_id", null: false
    t.string "title", collation: "pt-BR-x-icu"
    t.string "status"
    t.jsonb "sub_status", default: [], null: false
    t.decimal "price", precision: 12, scale: 2
    t.decimal "original_price", precision: 12, scale: 2
    t.decimal "sale_price", precision: 12, scale: 2
    t.decimal "regular_price", precision: 12, scale: 2
    t.integer "available_quantity"
    t.integer "sold_quantity"
    t.string "listing_type_id"
    t.string "category_id"
    t.string "logistic_type"
    t.boolean "free_shipping"
    t.boolean "catalog_listing"
    t.string "sku"
    t.integer "variations_count"
    t.string "permalink"
    t.string "thumbnail"
    t.decimal "health", precision: 5, scale: 2
    t.integer "pictures_count"
    t.boolean "has_video"
    t.jsonb "attrs_filled", default: [], null: false
    t.jsonb "attrs_missing_required", default: [], null: false
    t.jsonb "attrs_missing_main", default: [], null: false
    t.string "brand"
    t.string "model"
    t.integer "description_len"
    t.integer "quality_score"
    t.string "quality_level"
    t.jsonb "quality_pending", default: [], null: false
    t.decimal "fee_now", precision: 12, scale: 2
    t.decimal "ship_cost", precision: 12, scale: 2
    t.jsonb "price_ref"
    t.decimal "fee_at_ref", precision: 12, scale: 2
    t.decimal "ship_at_ref", precision: 12, scale: 2
    t.datetime "date_created"
    t.datetime "last_updated"
    t.datetime "details_checked_at"
    t.datetime "quality_checked_at"
    t.datetime "synced_at"
    t.jsonb "inventory_refs", default: [], null: false
    t.jsonb "fee_details"
    t.string "catalog_product_id"
    t.jsonb "item_relations", default: [], null: false
    t.string "catalog_status"
    t.decimal "catalog_price_to_win", precision: 12, scale: 2
    t.decimal "catalog_winner_price", precision: 12, scale: 2
    t.jsonb "catalog_reasons", default: [], null: false
    t.datetime "catalog_checked_at"
    t.decimal "ship_cost_free", precision: 12, scale: 2
    t.string "user_product_id"
    t.string "family_name"
    t.jsonb "ship_cost_tiers", default: {}, null: false
    t.boolean "has_clip"
    t.string "family_id"
    t.index ["ml_account_id", "family_id"], name: "index_ml_items_on_ml_account_id_and_family_id"
    t.index ["ml_account_id", "status"], name: "index_ml_items_on_ml_account_id_and_status"
    t.index ["ml_account_id"], name: "index_ml_items_on_ml_account_id"
    t.index ["user_product_id"], name: "index_ml_items_on_user_product_id"
  end

  create_table "ml_message_sends", force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.bigint "pack_id", null: false
    t.uuid "user_id"
    t.text "text", null: false
    t.boolean "ok", default: false, null: false
    t.string "error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  create_table "ml_oauth_states", primary_key: "state", id: :string, force: :cascade do |t|
    t.uuid "company_id", null: false
    t.uuid "user_id", null: false
    t.datetime "created_at", null: false
    t.index ["company_id"], name: "index_ml_oauth_states_on_company_id"
    t.index ["user_id"], name: "index_ml_oauth_states_on_user_id"
  end

  create_table "ml_order_items", primary_key: ["order_id", "item_id"], force: :cascade do |t|
    t.bigint "order_id", null: false
    t.string "item_id", null: false
    t.integer "quantity"
    t.decimal "unit_price", precision: 12, scale: 2
    t.decimal "sale_fee", precision: 12, scale: 2
    t.string "title"
    t.string "sku"
    t.string "listing_type_id"
    t.bigint "variation_id"
    t.index ["item_id"], name: "index_ml_order_items_on_item_id"
  end

  create_table "ml_orders", primary_key: "order_id", force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.string "status"
    t.datetime "date_created"
    t.datetime "date_closed"
    t.decimal "total_amount", precision: 12, scale: 2
    t.datetime "synced_at"
    t.jsonb "payload"
    t.bigint "shipping_id"
    t.bigint "pack_id"
    t.bigint "buyer_id"
    t.string "buyer_nickname"
    t.decimal "paid_amount", precision: 12, scale: 2
    t.jsonb "shipment"
    t.datetime "shipment_synced_at"
    t.jsonb "claims"
    t.datetime "claims_synced_at"
    t.string "buyer_name"
    t.string "buyer_doc_type"
    t.string "buyer_doc_number"
    t.string "buyer_city"
    t.string "buyer_state"
    t.datetime "billing_synced_at"
    t.datetime "messages_checked_at"
    t.decimal "sale_fee_gross", precision: 12, scale: 2
    t.decimal "sale_fee_rebate", precision: 12, scale: 2
    t.datetime "fee_rebate_synced_at"
    t.datetime "fee_rebate_checked_at"
    t.index ["ml_account_id", "date_created"], name: "index_ml_orders_on_ml_account_id_and_date_created"
    t.index ["ml_account_id"], name: "index_ml_orders_on_ml_account_id"
    t.index ["shipping_id"], name: "index_ml_orders_on_shipping_id"
  end

  create_table "ml_photo_jobs", force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.string "item_id", null: false
    t.uuid "user_id"
    t.integer "count", null: false
    t.text "instructions"
    t.jsonb "reference_urls", default: [], null: false
    t.string "model"
    t.string "status", default: "gerando", null: false
    t.text "error"
    t.datetime "published_at"
    t.text "publish_error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "published_item_id"
    t.index ["ml_account_id", "item_id"], name: "index_ml_photo_jobs_on_ml_account_id_and_item_id"
    t.index ["ml_account_id"], name: "index_ml_photo_jobs_on_ml_account_id"
    t.index ["user_id"], name: "index_ml_photo_jobs_on_user_id"
  end

  create_table "ml_promotion_actions", force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.string "item_id", null: false
    t.string "kind", null: false
    t.string "source", null: false
    t.string "from_promotion_id"
    t.string "from_type"
    t.string "from_name"
    t.decimal "from_price", precision: 12, scale: 2
    t.decimal "from_margin_pct", precision: 8, scale: 2
    t.string "to_promotion_id"
    t.string "to_type"
    t.string "to_name"
    t.decimal "to_price", precision: 12, scale: 2
    t.decimal "to_margin_pct", precision: 8, scale: 2
    t.decimal "gain", precision: 12, scale: 2
    t.boolean "ok", default: false, null: false
    t.string "error"
    t.uuid "user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "run_id"
    t.decimal "from_profit", precision: 12, scale: 2
    t.decimal "to_profit", precision: 12, scale: 2
    t.string "forced_reason"
    t.datetime "from_start"
    t.datetime "from_finish"
    t.datetime "to_start"
    t.datetime "to_finish"
    t.datetime "effective_at"
    t.index ["ml_account_id", "created_at"], name: "index_ml_promotion_actions_on_ml_account_id_and_created_at"
    t.index ["run_id"], name: "index_ml_promotion_actions_on_run_id"
    t.index ["user_id"], name: "index_ml_promotion_actions_on_user_id"
  end

  create_table "ml_promotion_drop_refs", force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.string "item_id", null: false
    t.decimal "margin_pct", precision: 6, scale: 2, null: false
    t.datetime "set_at", null: false
    t.string "source", null: false
    t.string "key", null: false
    t.uuid "user_id"
    t.jsonb "log", default: [], null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ml_account_id", "item_id"], name: "index_ml_promotion_drop_refs_on_ml_account_id_and_item_id", unique: true
    t.index ["user_id"], name: "index_ml_promotion_drop_refs_on_user_id"
  end

  create_table "ml_promotion_offers", force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.string "item_id", null: false
    t.string "promotion_id"
    t.string "promotion_type", null: false
    t.string "sub_type"
    t.string "name"
    t.string "status"
    t.decimal "price", precision: 12, scale: 2
    t.decimal "original_price", precision: 12, scale: 2
    t.decimal "min_price", precision: 12, scale: 2
    t.decimal "max_price", precision: 12, scale: 2
    t.decimal "max_top_price", precision: 12, scale: 2
    t.decimal "suggested_price", precision: 12, scale: 2
    t.decimal "fixed_amount", precision: 12, scale: 2
    t.decimal "meli_percentage", precision: 6, scale: 2
    t.decimal "seller_percentage", precision: 6, scale: 2
    t.datetime "start_date"
    t.datetime "finish_date"
    t.jsonb "fees"
    t.jsonb "payload"
    t.datetime "synced_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ml_account_id", "item_id"], name: "index_ml_promotion_offers_on_ml_account_id_and_item_id"
    t.index ["ml_account_id", "promotion_id"], name: "index_ml_promotion_offers_on_ml_account_id_and_promotion_id"
  end

  create_table "ml_promotion_runs", force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.string "mode", null: false
    t.string "trigger", null: false
    t.string "status", default: "running", null: false
    t.datetime "started_at", null: false
    t.datetime "finished_at"
    t.jsonb "totals", default: {}, null: false
    t.string "error"
    t.uuid "user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ml_account_id", "started_at"], name: "index_ml_promotion_runs_on_ml_account_id_and_started_at"
    t.index ["user_id"], name: "index_ml_promotion_runs_on_user_id"
  end

  create_table "ml_promotion_settings", force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.string "item_id", null: false
    t.string "sku"
    t.decimal "min_margin_pct", precision: 6, scale: 2
    t.decimal "max_margin_pct", precision: 6, scale: 2
    t.boolean "apply_to_sku", default: false, null: false
    t.boolean "automation_enabled", default: true, null: false
    t.uuid "updated_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "limit_mode", default: "margin", null: false
    t.decimal "min_price", precision: 12, scale: 2
    t.decimal "max_price", precision: 12, scale: 2
    t.boolean "apply_to_variations", default: false, null: false
    t.text "rules_note"
    t.datetime "review_dismissed_at"
    t.uuid "review_dismissed_by_id"
    t.string "temp_limit_mode"
    t.decimal "temp_min_margin_pct", precision: 6, scale: 2
    t.decimal "temp_max_margin_pct", precision: 6, scale: 2
    t.decimal "temp_min_price", precision: 12, scale: 2
    t.decimal "temp_max_price", precision: 12, scale: 2
    t.date "temp_until"
    t.string "review_dismissed_promo"
    t.index ["ml_account_id", "item_id"], name: "index_ml_promotion_settings_unique", unique: true
    t.index ["review_dismissed_by_id"], name: "index_ml_promotion_settings_on_review_dismissed_by_id"
    t.index ["updated_by_id"], name: "index_ml_promotion_settings_on_updated_by_id"
  end

  create_table "ml_promotions", force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.string "promotion_id", null: false
    t.string "promotion_type", null: false
    t.string "sub_type"
    t.string "name"
    t.string "status"
    t.datetime "start_date"
    t.datetime "finish_date"
    t.datetime "deadline_date"
    t.jsonb "payload"
    t.datetime "synced_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ml_account_id", "promotion_id"], name: "index_ml_promotions_unique", unique: true
  end

  create_table "ml_question_answers", force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.bigint "question_id", null: false
    t.uuid "user_id"
    t.text "text", null: false
    t.boolean "ok", default: false, null: false
    t.string "error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ml_account_id", "question_id"], name: "index_ml_question_answers_on_ml_account_id_and_question_id"
  end

  create_table "ml_questions", force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.bigint "question_id", null: false
    t.string "item_id"
    t.string "status"
    t.text "text"
    t.datetime "date_created"
    t.bigint "from_id"
    t.text "answer_text"
    t.string "answer_status"
    t.datetime "answer_date"
    t.boolean "hold", default: false, null: false
    t.jsonb "payload", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "from_nickname"
    t.string "from_name"
    t.index ["ml_account_id", "question_id"], name: "index_ml_questions_on_ml_account_id_and_question_id", unique: true
    t.index ["ml_account_id", "status", "date_created"], name: "idx_on_ml_account_id_status_date_created_822772d100"
  end

  create_table "ml_stock_syncs", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.string "item_id", null: false
    t.bigint "variation_id"
    t.string "sku"
    t.integer "before"
    t.integer "after", null: false
    t.string "reason"
    t.boolean "ok", default: false, null: false
    t.string "error"
    t.datetime "created_at", null: false
    t.index ["ml_account_id", "created_at"], name: "index_ml_stock_syncs_on_ml_account_id_and_created_at"
    t.index ["ml_account_id"], name: "index_ml_stock_syncs_on_ml_account_id"
  end

  create_table "ml_sync_runs", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.datetime "started_at", null: false
    t.datetime "finished_at"
    t.boolean "ok"
    t.integer "items"
    t.integer "orders"
    t.text "detail"
    t.index ["ml_account_id", "started_at"], name: "index_ml_sync_runs_on_ml_account_id_and_started_at"
    t.index ["ml_account_id"], name: "index_ml_sync_runs_on_ml_account_id"
  end

  create_table "mp_payments", force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.bigint "payment_id", null: false
    t.bigint "order_id"
    t.string "description"
    t.string "operation_type"
    t.string "status"
    t.string "status_detail"
    t.datetime "date_created"
    t.datetime "date_approved"
    t.datetime "date_last_updated"
    t.datetime "money_release_date"
    t.string "money_release_status"
    t.decimal "transaction_amount", precision: 12, scale: 2
    t.decimal "refunded_amount", precision: 12, scale: 2, default: "0.0"
    t.decimal "net_received", precision: 12, scale: 2
    t.decimal "ml_fee", precision: 12, scale: 2, default: "0.0"
    t.decimal "mp_fee", precision: 12, scale: 2, default: "0.0"
    t.decimal "financing_fee", precision: 12, scale: 2, default: "0.0"
    t.decimal "shipping_fee", precision: 12, scale: 2, default: "0.0"
    t.decimal "coupon_amount", precision: 12, scale: 2, default: "0.0"
    t.decimal "other_charges", precision: 12, scale: 2, default: "0.0"
    t.jsonb "charges", default: [], null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ml_account_id", "date_approved"], name: "index_mp_payments_on_ml_account_id_and_date_approved"
    t.index ["ml_account_id", "order_id"], name: "index_mp_payments_on_ml_account_id_and_order_id"
    t.index ["ml_account_id", "payment_id"], name: "index_mp_payments_on_ml_account_id_and_payment_id", unique: true
    t.index ["ml_account_id"], name: "index_mp_payments_on_ml_account_id"
  end

  create_table "mp_release_lines", force: :cascade do |t|
    t.uuid "ml_account_id", null: false
    t.string "file_name", null: false
    t.string "line_key", null: false
    t.datetime "date"
    t.bigint "source_id"
    t.string "external_reference"
    t.string "record_type"
    t.string "description"
    t.decimal "net_credit", precision: 12, scale: 2, default: "0.0"
    t.decimal "net_debit", precision: 12, scale: 2, default: "0.0"
    t.decimal "gross", precision: 12, scale: 2, default: "0.0"
    t.decimal "mp_fee", precision: 12, scale: 2, default: "0.0"
    t.decimal "financing_fee", precision: 12, scale: 2, default: "0.0"
    t.decimal "shipping_fee", precision: 12, scale: 2, default: "0.0"
    t.decimal "coupon_amount", precision: 12, scale: 2, default: "0.0"
    t.decimal "balance", precision: 14, scale: 2
    t.bigint "order_id"
    t.bigint "shipping_id"
    t.bigint "pack_id"
    t.string "payment_method"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ml_account_id", "date"], name: "index_mp_release_lines_on_ml_account_id_and_date"
    t.index ["ml_account_id", "line_key"], name: "index_mp_release_lines_on_ml_account_id_and_line_key", unique: true
    t.index ["ml_account_id", "order_id"], name: "index_mp_release_lines_on_ml_account_id_and_order_id"
    t.index ["ml_account_id"], name: "index_mp_release_lines_on_ml_account_id"
  end

  create_table "olist_changes", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "company_id", null: false
    t.uuid "user_id"
    t.bigint "olist_product_id", null: false
    t.string "kind", null: false
    t.jsonb "before", default: {}, null: false
    t.jsonb "request", default: {}, null: false
    t.jsonb "response", default: {}, null: false
    t.string "status", default: "pending", null: false
    t.string "error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "created_at"], name: "index_olist_changes_on_company_id_and_created_at"
    t.index ["user_id"], name: "index_olist_changes_on_user_id"
  end

  create_table "olist_connections", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "company_id", null: false
    t.uuid "connected_by_user_id"
    t.text "access_token", null: false
    t.text "refresh_token", null: false
    t.datetime "expires_at"
    t.datetime "refresh_expires_at"
    t.string "status", default: "active", null: false
    t.string "last_error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "costs_status"
    t.datetime "costs_checked_at"
    t.text "api_v2_token"
    t.string "api_v2_status"
    t.string "api_v2_account"
    t.datetime "api_v2_checked_at"
    t.index ["company_id"], name: "index_olist_connections_on_company_id", unique: true
    t.index ["connected_by_user_id"], name: "index_olist_connections_on_connected_by_user_id"
  end

  create_table "olist_oauth_states", primary_key: "state", id: :string, force: :cascade do |t|
    t.uuid "company_id", null: false
    t.uuid "user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id"], name: "index_olist_oauth_states_on_company_id"
    t.index ["user_id"], name: "index_olist_oauth_states_on_user_id"
  end

  create_table "olist_products", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "company_id", null: false
    t.bigint "olist_id", null: false
    t.string "sku"
    t.string "description"
    t.string "kind"
    t.string "status"
    t.string "variation_kind"
    t.string "unit"
    t.string "gtin"
    t.decimal "price", precision: 14, scale: 2
    t.decimal "promo_price", precision: 14, scale: 2
    t.decimal "cost_price", precision: 14, scale: 2
    t.decimal "avg_cost_price", precision: 14, scale: 2
    t.decimal "stock_balance", precision: 14, scale: 3
    t.decimal "stock_reserved", precision: 14, scale: 3
    t.decimal "stock_available", precision: 14, scale: 3
    t.string "stock_location"
    t.jsonb "stock_deposits", default: [], null: false
    t.datetime "olist_created_at"
    t.datetime "olist_updated_at"
    t.datetime "synced_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "parent_olist_id"
    t.jsonb "variation_ids", default: [], null: false
    t.datetime "variations_source_updated_at"
    t.decimal "fifo_unit_cost", precision: 14, scale: 4
    t.decimal "fifo_stock_value", precision: 16, scale: 2
    t.decimal "fifo_units", precision: 14, scale: 3
    t.decimal "fifo_units_without_cost", precision: 14, scale: 3
    t.jsonb "fifo_layers", default: [], null: false
    t.decimal "fifo_shortfall", precision: 14, scale: 3
    t.decimal "fifo_balance_at_calc", precision: 14, scale: 3
    t.datetime "fifo_calculated_at"
    t.datetime "movements_synced_at"
    t.jsonb "kit_components", default: [], null: false
    t.datetime "kit_checked_at"
    t.decimal "fifo_last_entry_cost", precision: 12, scale: 4
    t.datetime "hidden_at"
    t.uuid "hidden_by_user_id"
    t.index ["company_id", "hidden_at"], name: "index_olist_products_on_company_id_and_hidden_at"
    t.index ["company_id", "olist_id"], name: "index_olist_products_on_company_id_and_olist_id", unique: true
    t.index ["company_id", "parent_olist_id"], name: "index_olist_products_on_company_id_and_parent_olist_id"
    t.index ["company_id", "sku"], name: "index_olist_products_on_company_id_and_sku"
    t.index ["company_id", "status"], name: "index_olist_products_on_company_id_and_status"
  end

  create_table "olist_stock_movements", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "company_id", null: false
    t.bigint "olist_product_id", null: false
    t.bigint "movement_id", null: false
    t.bigint "deposit_id"
    t.string "kind", null: false
    t.decimal "quantity", precision: 14, scale: 3, default: "0.0", null: false
    t.decimal "price", precision: 14, scale: 4
    t.datetime "moved_at"
    t.string "origin"
    t.string "note"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "olist_product_id", "moved_at"], name: "index_olist_movements_by_product_date"
    t.index ["company_id", "olist_product_id", "movement_id"], name: "index_olist_movements_unique", unique: true
  end

  create_table "olist_sync_runs", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "company_id", null: false
    t.uuid "requested_by_user_id"
    t.string "trigger", default: "auto", null: false
    t.string "status", default: "running", null: false
    t.integer "products_count"
    t.string "error"
    t.datetime "started_at", null: false
    t.datetime "finished_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "started_at"], name: "index_olist_sync_runs_on_company_id_and_started_at"
    t.index ["requested_by_user_id"], name: "index_olist_sync_runs_on_requested_by_user_id"
  end

  create_table "plans", force: :cascade do |t|
    t.string "name", null: false
    t.decimal "monthly_price", precision: 10, scale: 2
    t.decimal "annual_price", precision: 10, scale: 2
    t.integer "trial_days", default: 7, null: false
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "key"
    t.integer "position", default: 0, null: false
    t.integer "sales_limit"
    t.integer "text_limit"
    t.integer "trial_text_limit", default: 150, null: false
    t.decimal "implementation_fee", precision: 10, scale: 2, default: "497.0", null: false
    t.decimal "founder_annual_price", precision: 10, scale: 2
    t.integer "ml_accounts_limit", default: 1
    t.index ["key"], name: "index_plans_on_key", unique: true, where: "(key IS NOT NULL)"
  end

  create_table "platform_settings", force: :cascade do |t|
    t.text "openrouter_api_key"
    t.string "ai_text_model", default: "anthropic/claude-sonnet-5", null: false
    t.string "ai_vision_model"
    t.string "ai_image_model", default: "google/gemini-3-pro-image", null: false
    t.string "ai_alert_model"
    t.string "ai_alert_message"
    t.datetime "ai_alert_at"
    t.string "updated_by_email"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "shopee_partner_id"
    t.text "shopee_partner_key"
    t.string "shopee_env", default: "sandbox", null: false
    t.jsonb "credit_packages", default: [{"price" => 17.0, "credits" => 10}, {"price" => 48.0, "credits" => 30}, {"price" => 75.0, "credits" => 50}, {"price" => 145.0, "credits" => 100}], null: false
    t.integer "credit_monthly", default: 20, null: false
    t.integer "credit_annual", default: 240, null: false
    t.integer "credit_trial_monthly", default: 5, null: false
    t.integer "credit_trial_annual", default: 20, null: false
    t.integer "credit_validity_months", default: 12, null: false
  end

  create_table "question_templates", force: :cascade do |t|
    t.uuid "company_id", null: false
    t.string "title", null: false
    t.text "body", null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "kind", default: "pergunta", null: false
    t.index ["company_id", "kind"], name: "index_question_templates_on_company_id_and_kind"
    t.index ["company_id", "position"], name: "index_question_templates_on_company_id_and_position"
  end

  create_table "radar_collections", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "company_id", null: false
    t.uuid "requested_by_user_id"
    t.string "category_path", null: false
    t.string "status", default: "requested", null: false
    t.string "error"
    t.integer "items_count"
    t.datetime "started_at"
    t.datetime "finished_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "category_path"], name: "index_radar_collections_one_active_per_category", unique: true, where: "((status)::text = ANY (ARRAY[('requested'::character varying)::text, ('collecting'::character varying)::text]))"
    t.index ["company_id"], name: "index_radar_collections_on_company_id"
    t.index ["requested_by_user_id"], name: "index_radar_collections_on_requested_by_user_id"
  end

  create_table "radar_searches", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "company_id", null: false
    t.uuid "user_id"
    t.string "category_path", null: false
    t.jsonb "filters", default: {}, null: false
    t.date "data_ref"
    t.integer "total_items", default: 0, null: false
    t.bigint "total_sold", default: 0, null: false
    t.decimal "total_revenue", precision: 16, scale: 2, default: "0.0", null: false
    t.decimal "median_price", precision: 12, scale: 2, default: "0.0", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "created_at"], name: "index_radar_searches_on_company_id_and_created_at"
    t.index ["user_id"], name: "index_radar_searches_on_user_id"
  end

  create_table "return_invoice_emissions", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "company_id", null: false
    t.uuid "ml_account_id", null: false
    t.uuid "user_id"
    t.bigint "claim_id", null: false
    t.bigint "order_id"
    t.string "status", default: "processando", null: false
    t.boolean "restock", default: true, null: false
    t.bigint "sale_invoice_id"
    t.string "sale_number"
    t.string "sale_serie"
    t.string "sale_key"
    t.string "cfop"
    t.bigint "nature_id"
    t.string "nature_name"
    t.jsonb "items", default: [], null: false
    t.decimal "amount", precision: 12, scale: 2
    t.bigint "invoice_id"
    t.string "number"
    t.string "serie"
    t.string "access_key"
    t.string "sefaz_status"
    t.string "link"
    t.boolean "authorized", default: false, null: false
    t.string "stock_status"
    t.text "error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id"], name: "index_return_invoice_emissions_on_company_id"
    t.index ["ml_account_id", "claim_id"], name: "index_return_invoice_emissions_on_ml_account_id_and_claim_id"
    t.index ["ml_account_id"], name: "index_return_invoice_emissions_on_ml_account_id"
    t.index ["user_id"], name: "index_return_invoice_emissions_on_user_id"
  end

  create_table "sessions", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "user_id", null: false
    t.string "token_digest", null: false
    t.datetime "expires_at", null: false
    t.string "ip"
    t.string "user_agent"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["token_digest"], name: "index_sessions_on_token_digest", unique: true
    t.index ["user_id"], name: "index_sessions_on_user_id"
  end

  create_table "shopee_items", id: false, force: :cascade do |t|
    t.uuid "shopee_shop_id", null: false
    t.bigint "item_id", null: false
    t.string "name"
    t.string "sku"
    t.string "status"
    t.decimal "price", precision: 12, scale: 2
    t.decimal "original_price", precision: 12, scale: 2
    t.integer "stock"
    t.integer "category_id"
    t.string "image_url"
    t.boolean "has_model", default: false, null: false
    t.datetime "updated_at_shopee"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["shopee_shop_id", "item_id"], name: "index_shopee_items_on_shopee_shop_id_and_item_id", unique: true
    t.index ["shopee_shop_id"], name: "index_shopee_items_on_shopee_shop_id"
  end

  create_table "shopee_oauth_states", primary_key: "state", id: :string, force: :cascade do |t|
    t.uuid "company_id", null: false
    t.uuid "user_id", null: false
    t.datetime "created_at", null: false
    t.index ["company_id"], name: "index_shopee_oauth_states_on_company_id"
    t.index ["user_id"], name: "index_shopee_oauth_states_on_user_id"
  end

  create_table "shopee_shops", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "company_id", null: false
    t.uuid "connected_by_user_id"
    t.bigint "shop_id", null: false
    t.string "shop_name"
    t.string "region"
    t.string "env", default: "sandbox", null: false
    t.string "status", default: "active", null: false
    t.text "access_token"
    t.text "refresh_token"
    t.datetime "expires_at"
    t.datetime "refresh_expires_at"
    t.datetime "items_synced_at"
    t.string "last_error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "shop_id"], name: "index_shopee_shops_on_company_id_and_shop_id", unique: true
    t.index ["company_id"], name: "index_shopee_shops_on_company_id"
    t.index ["connected_by_user_id"], name: "index_shopee_shops_on_connected_by_user_id"
  end

  create_table "solid_cache_entries", force: :cascade do |t|
    t.binary "key", null: false
    t.binary "value", null: false
    t.datetime "created_at", null: false
    t.bigint "key_hash", null: false
    t.integer "byte_size", null: false
    t.index ["byte_size"], name: "index_solid_cache_entries_on_byte_size"
    t.index ["key_hash", "byte_size"], name: "index_solid_cache_entries_on_key_hash_and_byte_size"
    t.index ["key_hash"], name: "index_solid_cache_entries_on_key_hash", unique: true
  end

  create_table "solid_queue_batch_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.bigint "batch_id", null: false
    t.datetime "created_at", null: false
    t.index ["batch_id"], name: "index_solid_queue_batch_executions_on_batch_id"
    t.index ["job_id"], name: "index_solid_queue_batch_executions_on_job_id", unique: true
  end

  create_table "solid_queue_batches", force: :cascade do |t|
    t.string "active_job_batch_id"
    t.string "description"
    t.text "on_finish"
    t.text "on_success"
    t.text "on_failure"
    t.text "metadata"
    t.integer "total_jobs", default: 0, null: false
    t.integer "completed_jobs", default: 0, null: false
    t.integer "failed_jobs", default: 0, null: false
    t.datetime "enqueued_at"
    t.datetime "finished_at"
    t.datetime "failed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["active_job_batch_id"], name: "index_solid_queue_batches_on_active_job_batch_id", unique: true
    t.index ["finished_at"], name: "index_solid_queue_batches_on_finished_at"
  end

  create_table "solid_queue_blocked_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.string "concurrency_key", null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.index ["concurrency_key", "priority", "job_id"], name: "index_solid_queue_blocked_executions_for_release"
    t.index ["expires_at", "concurrency_key"], name: "index_solid_queue_blocked_executions_for_maintenance"
    t.index ["job_id"], name: "index_solid_queue_blocked_executions_on_job_id", unique: true
  end

  create_table "solid_queue_claimed_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.bigint "process_id"
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_claimed_executions_on_job_id", unique: true
    t.index ["process_id", "job_id"], name: "index_solid_queue_claimed_executions_on_process_id_and_job_id"
  end

  create_table "solid_queue_failed_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.text "error"
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_failed_executions_on_job_id", unique: true
  end

  create_table "solid_queue_jobs", force: :cascade do |t|
    t.string "queue_name", null: false
    t.string "class_name", null: false
    t.text "arguments"
    t.integer "priority", default: 0, null: false
    t.string "active_job_id"
    t.datetime "scheduled_at"
    t.datetime "finished_at"
    t.string "concurrency_key"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "batch_id"
    t.index ["active_job_id"], name: "index_solid_queue_jobs_on_active_job_id"
    t.index ["batch_id"], name: "index_solid_queue_jobs_on_batch_id"
    t.index ["class_name"], name: "index_solid_queue_jobs_on_class_name"
    t.index ["finished_at"], name: "index_solid_queue_jobs_on_finished_at"
    t.index ["queue_name", "finished_at"], name: "index_solid_queue_jobs_for_filtering"
    t.index ["scheduled_at", "finished_at"], name: "index_solid_queue_jobs_for_alerting"
  end

  create_table "solid_queue_pauses", force: :cascade do |t|
    t.string "queue_name", null: false
    t.datetime "created_at", null: false
    t.index ["queue_name"], name: "index_solid_queue_pauses_on_queue_name", unique: true
  end

  create_table "solid_queue_processes", force: :cascade do |t|
    t.string "kind", null: false
    t.datetime "last_heartbeat_at", null: false
    t.bigint "supervisor_id"
    t.integer "pid", null: false
    t.string "hostname"
    t.text "metadata"
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.index ["last_heartbeat_at"], name: "index_solid_queue_processes_on_last_heartbeat_at"
    t.index ["name", "supervisor_id"], name: "index_solid_queue_processes_on_name_and_supervisor_id", unique: true
    t.index ["supervisor_id"], name: "index_solid_queue_processes_on_supervisor_id"
  end

  create_table "solid_queue_ready_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_ready_executions_on_job_id", unique: true
    t.index ["priority", "job_id"], name: "index_solid_queue_poll_all"
    t.index ["queue_name", "priority", "job_id"], name: "index_solid_queue_poll_by_queue"
  end

  create_table "solid_queue_recurring_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "task_key", null: false
    t.datetime "run_at", null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_recurring_executions_on_job_id", unique: true
    t.index ["task_key", "run_at"], name: "index_solid_queue_recurring_executions_on_task_key_and_run_at", unique: true
  end

  create_table "solid_queue_recurring_tasks", force: :cascade do |t|
    t.string "key", null: false
    t.string "schedule", null: false
    t.string "command", limit: 2048
    t.string "class_name"
    t.text "arguments"
    t.string "queue_name"
    t.integer "priority", default: 0
    t.boolean "static", default: true, null: false
    t.text "description"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_solid_queue_recurring_tasks_on_key", unique: true
    t.index ["static"], name: "index_solid_queue_recurring_tasks_on_static"
  end

  create_table "solid_queue_scheduled_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.datetime "scheduled_at", null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_scheduled_executions_on_job_id", unique: true
    t.index ["scheduled_at", "priority", "job_id"], name: "index_solid_queue_dispatch_all"
  end

  create_table "solid_queue_semaphores", force: :cascade do |t|
    t.string "key", null: false
    t.integer "value", default: 1, null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["expires_at"], name: "index_solid_queue_semaphores_on_expires_at"
    t.index ["key", "value"], name: "index_solid_queue_semaphores_on_key_and_value"
    t.index ["key"], name: "index_solid_queue_semaphores_on_key", unique: true
  end

  create_table "stock_movements", force: :cascade do |t|
    t.uuid "company_id", null: false
    t.bigint "catalog_product_id", null: false
    t.string "variation_key"
    t.string "kind", null: false
    t.decimal "quantity", precision: 14, scale: 3, null: false
    t.decimal "unit_cost", precision: 14, scale: 4
    t.date "moved_on", null: false
    t.string "deposit"
    t.text "note"
    t.string "origin", default: "manual", null: false
    t.string "origin_ref"
    t.uuid "ml_account_id"
    t.decimal "balance_after", precision: 14, scale: 3
    t.uuid "user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["catalog_product_id", "variation_key", "ml_account_id", "moved_on", "id"], name: "index_stock_movements_on_product_slot"
    t.index ["catalog_product_id"], name: "index_stock_movements_on_catalog_product_id"
    t.index ["company_id", "origin", "origin_ref"], name: "index_stock_movements_on_origin", unique: true, where: "(origin_ref IS NOT NULL)"
    t.index ["company_id"], name: "index_stock_movements_on_company_id"
    t.index ["ml_account_id"], name: "index_stock_movements_on_ml_account_id"
    t.index ["user_id"], name: "index_stock_movements_on_user_id"
  end

  create_table "subscriptions", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "company_id", null: false
    t.bigint "plan_id"
    t.string "cycle", default: "monthly", null: false
    t.string "status", default: "trialing", null: false
    t.decimal "price", precision: 10, scale: 2
    t.datetime "trial_ends_at"
    t.datetime "current_period_ends_at"
    t.datetime "canceled_at"
    t.string "provider"
    t.string "provider_customer_id"
    t.string "provider_subscription_id"
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "card_brand"
    t.string "card_last4"
    t.string "last_payment_status"
    t.string "last_payment_error"
    t.datetime "last_payment_at"
    t.datetime "founder_until"
    t.integer "sales_last_month"
    t.integer "sales_over_months", default: 0, null: false
    t.date "sales_checked_month"
    t.string "implementation_payment_id"
    t.string "implementation_invoice_url"
    t.string "implementation_status"
    t.index ["company_id"], name: "index_subscriptions_on_company_id", unique: true
    t.index ["plan_id"], name: "index_subscriptions_on_plan_id"
    t.index ["provider_subscription_id"], name: "index_subscriptions_on_provider_subscription_id", unique: true, where: "(provider_subscription_id IS NOT NULL)"
  end

  create_table "terms_acceptances", force: :cascade do |t|
    t.uuid "company_id"
    t.uuid "user_id"
    t.string "email", null: false
    t.string "terms_version", null: false
    t.string "privacy_version", null: false
    t.datetime "accepted_at", null: false
    t.string "ip"
    t.string "user_agent"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id"], name: "index_terms_acceptances_on_company_id"
    t.index ["user_id"], name: "index_terms_acceptances_on_user_id"
  end

  create_table "users", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "company_id", null: false
    t.string "name", null: false
    t.string "email", null: false
    t.string "password_digest", null: false
    t.string "role", default: "member", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.jsonb "permissions", default: {}, null: false
    t.boolean "platform_admin", default: false, null: false
    t.index ["company_id"], name: "index_users_on_company_id"
    t.index ["email"], name: "index_users_on_email", unique: true
  end

  add_foreign_key "ai_plans", "ml_accounts", on_delete: :cascade
  add_foreign_key "ai_usages", "companies", on_delete: :cascade
  add_foreign_key "catalog_image_generations", "catalog_products", on_delete: :nullify
  add_foreign_key "catalog_image_generations", "companies"
  add_foreign_key "catalog_image_generations", "users"
  add_foreign_key "catalog_product_assets", "catalog_products", on_delete: :cascade
  add_foreign_key "catalog_products", "companies", on_delete: :cascade
  add_foreign_key "catalog_products", "users", column: "created_by_id", on_delete: :nullify
  add_foreign_key "catalog_publications", "catalog_products", on_delete: :cascade
  add_foreign_key "catalog_publications", "companies", on_delete: :cascade
  add_foreign_key "catalog_publications", "ml_accounts", on_delete: :nullify
  add_foreign_key "catalog_publications", "users", column: "created_by_id", on_delete: :nullify
  add_foreign_key "catalog_publications", "users", column: "published_by_id", on_delete: :nullify
  add_foreign_key "companies", "users", column: "owner_user_id", on_delete: :nullify
  add_foreign_key "credit_entries", "companies", on_delete: :cascade
  add_foreign_key "credit_entries", "users", on_delete: :nullify
  add_foreign_key "credit_lots", "companies", on_delete: :cascade
  add_foreign_key "credit_lots", "credit_purchases", on_delete: :nullify
  add_foreign_key "credit_lots", "users", column: "created_by_id", on_delete: :nullify
  add_foreign_key "credit_purchases", "companies", on_delete: :cascade
  add_foreign_key "credit_purchases", "users", on_delete: :nullify
  add_foreign_key "erp_invoices", "companies"
  add_foreign_key "erp_invoices", "ml_accounts"
  add_foreign_key "erp_invoices", "users"
  add_foreign_key "finance_entries", "ml_accounts", on_delete: :cascade
  add_foreign_key "finance_entries", "users", on_delete: :nullify
  add_foreign_key "fixed_expenses", "companies", on_delete: :cascade
  add_foreign_key "fixed_expenses", "users", on_delete: :nullify
  add_foreign_key "item_metrics", "ml_accounts", on_delete: :cascade
  add_foreign_key "ml_accounts", "companies", on_delete: :cascade
  add_foreign_key "ml_accounts", "users", column: "connected_by_user_id", on_delete: :nullify
  add_foreign_key "ml_ad_campaigns", "ml_accounts", on_delete: :cascade
  add_foreign_key "ml_ad_daily_metrics", "ml_accounts", on_delete: :cascade
  add_foreign_key "ml_ad_day_syncs", "ml_accounts", on_delete: :cascade
  add_foreign_key "ml_ad_decisions", "ml_accounts"
  add_foreign_key "ml_ad_decisions", "users"
  add_foreign_key "ml_ad_item_dailies", "ml_accounts", on_delete: :cascade
  add_foreign_key "ml_ad_items", "ml_accounts", on_delete: :cascade
  add_foreign_key "ml_billing_charges", "ml_accounts", on_delete: :cascade
  add_foreign_key "ml_catalog_checks", "ml_accounts"
  add_foreign_key "ml_catalog_checks", "ml_promotion_actions", column: "action_id"
  add_foreign_key "ml_claim_actions", "ml_accounts", on_delete: :cascade
  add_foreign_key "ml_claim_actions", "users", on_delete: :nullify
  add_foreign_key "ml_claim_contests", "ml_accounts", on_delete: :cascade
  add_foreign_key "ml_claim_contests", "users", on_delete: :nullify
  add_foreign_key "ml_claim_replies", "ml_accounts", on_delete: :cascade
  add_foreign_key "ml_claim_replies", "users", on_delete: :nullify
  add_foreign_key "ml_claims", "ml_accounts", on_delete: :cascade
  add_foreign_key "ml_costs", "companies", on_delete: :cascade
  add_foreign_key "ml_dce_emissions", "companies"
  add_foreign_key "ml_dce_emissions", "ml_accounts"
  add_foreign_key "ml_dce_emissions", "users"
  add_foreign_key "ml_full_inbounds", "ml_accounts", on_delete: :cascade
  add_foreign_key "ml_full_inbounds", "users", on_delete: :nullify
  add_foreign_key "ml_full_replenishments", "ml_accounts", on_delete: :cascade
  add_foreign_key "ml_full_stocks", "ml_accounts", on_delete: :cascade
  add_foreign_key "ml_generated_photos", "ml_photo_jobs", on_delete: :cascade
  add_foreign_key "ml_item_visits", "ml_accounts", on_delete: :cascade
  add_foreign_key "ml_items", "ml_accounts", on_delete: :cascade
  add_foreign_key "ml_oauth_states", "companies", on_delete: :cascade
  add_foreign_key "ml_oauth_states", "users", on_delete: :cascade
  add_foreign_key "ml_order_items", "ml_orders", column: "order_id", primary_key: "order_id", on_delete: :cascade
  add_foreign_key "ml_orders", "ml_accounts", on_delete: :cascade
  add_foreign_key "ml_photo_jobs", "ml_accounts", on_delete: :cascade
  add_foreign_key "ml_photo_jobs", "users", on_delete: :nullify
  add_foreign_key "ml_promotion_actions", "ml_accounts", on_delete: :cascade
  add_foreign_key "ml_promotion_actions", "ml_promotion_runs", column: "run_id", on_delete: :cascade
  add_foreign_key "ml_promotion_actions", "users", on_delete: :nullify
  add_foreign_key "ml_promotion_drop_refs", "ml_accounts", on_delete: :cascade
  add_foreign_key "ml_promotion_drop_refs", "users", on_delete: :nullify
  add_foreign_key "ml_promotion_offers", "ml_accounts", on_delete: :cascade
  add_foreign_key "ml_promotion_runs", "ml_accounts", on_delete: :cascade
  add_foreign_key "ml_promotion_runs", "users", on_delete: :nullify
  add_foreign_key "ml_promotion_settings", "ml_accounts", on_delete: :cascade
  add_foreign_key "ml_promotion_settings", "users", column: "review_dismissed_by_id", on_delete: :nullify
  add_foreign_key "ml_promotion_settings", "users", column: "updated_by_id", on_delete: :nullify
  add_foreign_key "ml_promotions", "ml_accounts", on_delete: :cascade
  add_foreign_key "ml_stock_syncs", "ml_accounts", on_delete: :cascade
  add_foreign_key "ml_sync_runs", "ml_accounts", on_delete: :cascade
  add_foreign_key "mp_payments", "ml_accounts", on_delete: :cascade
  add_foreign_key "mp_release_lines", "ml_accounts", on_delete: :cascade
  add_foreign_key "olist_changes", "companies", on_delete: :cascade
  add_foreign_key "olist_changes", "users", on_delete: :nullify
  add_foreign_key "olist_connections", "companies", on_delete: :cascade
  add_foreign_key "olist_connections", "users", column: "connected_by_user_id", on_delete: :nullify
  add_foreign_key "olist_oauth_states", "companies", on_delete: :cascade
  add_foreign_key "olist_oauth_states", "users", on_delete: :cascade
  add_foreign_key "olist_products", "companies", on_delete: :cascade
  add_foreign_key "olist_stock_movements", "companies", on_delete: :cascade
  add_foreign_key "olist_sync_runs", "companies", on_delete: :cascade
  add_foreign_key "olist_sync_runs", "users", column: "requested_by_user_id", on_delete: :nullify
  add_foreign_key "radar_collections", "companies", on_delete: :cascade
  add_foreign_key "radar_collections", "users", column: "requested_by_user_id", on_delete: :nullify
  add_foreign_key "radar_searches", "companies", on_delete: :cascade
  add_foreign_key "radar_searches", "users", on_delete: :nullify
  add_foreign_key "return_invoice_emissions", "companies"
  add_foreign_key "return_invoice_emissions", "ml_accounts"
  add_foreign_key "return_invoice_emissions", "users"
  add_foreign_key "sessions", "users", on_delete: :cascade
  add_foreign_key "shopee_items", "shopee_shops", on_delete: :cascade
  add_foreign_key "shopee_oauth_states", "companies"
  add_foreign_key "shopee_oauth_states", "users"
  add_foreign_key "shopee_shops", "companies"
  add_foreign_key "shopee_shops", "users", column: "connected_by_user_id"
  add_foreign_key "solid_queue_batch_executions", "solid_queue_batches", column: "batch_id", on_delete: :cascade
  add_foreign_key "solid_queue_batch_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_blocked_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_claimed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_failed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_ready_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_recurring_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_scheduled_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "stock_movements", "catalog_products", on_delete: :cascade
  add_foreign_key "stock_movements", "companies"
  add_foreign_key "stock_movements", "ml_accounts", on_delete: :cascade
  add_foreign_key "stock_movements", "users"
  add_foreign_key "subscriptions", "companies", on_delete: :cascade
  add_foreign_key "subscriptions", "plans"
  add_foreign_key "terms_acceptances", "companies", on_delete: :nullify
  add_foreign_key "terms_acceptances", "users", on_delete: :nullify
  add_foreign_key "users", "companies", on_delete: :cascade
end
