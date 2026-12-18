Rails.application.routes.draw do
  get "up" => "rails/health#show", as: :rails_health_check

  namespace :auth do
    post "sign_up", to: "registrations#create"
    get "plan", to: "plans#show"
    post "sign_in", to: "sessions#create"
    delete "sign_out", to: "sessions#destroy"
    get "ml/callback", to: "ml_callbacks#show"
    get "olist/callback", to: "olist_callbacks#show"
    get "shopee/callback", to: "shopee_callbacks#show"
  end

  namespace :webhooks do
    post "ml", to: "ml#create"
    post "asaas", to: "asaas#create"
  end

  scope :api do
    get "me", to: "me#show"
    get "subscription", to: "subscription#show"
    post "subscription/card", to: "subscription#card"
    post "subscription/refresh", to: "subscription#refresh"
    post "subscription/cancel", to: "subscription#cancel"

    namespace :admin do
      resources :companies, only: [ :index, :show, :update, :destroy ] do
        post :owner_password, on: :member
      end
      get "plan", to: "plans#show"
      patch "plan", to: "plans#update"
      get "ai", to: "ai#show"
      get "shopee", to: "shopee#show"
      patch "shopee", to: "shopee#update"
      patch "ai", to: "ai#update"
    end
    resource :company, only: [ :show, :update, :destroy ], controller: "company"
    resources :users, only: [ :index, :create, :update, :destroy ]

    resources :shopee_shops, only: [ :index, :destroy ] do
      post :authorize, on: :collection
      post :connect, on: :collection
      post :sync, on: :member
      get :items, on: :member
    end
    resources :ml_accounts, only: [ :index, :destroy, :update ] do
      post :authorize, on: :collection
      post :connect, on: :collection
      # configurações por conta (15/12/2026): impostos, margens, Anúncios, Ads e Promoções
      patch :settings, on: :member, action: :update_settings
      post "settings/copy", on: :member, action: :copy_settings
    end

    resources :radar_collections, path: "radar/collections", only: [ :index, :create, :destroy ]
    resources :radar_searches, path: "radar/searches", only: [ :index, :show, :create ]

    get "erp", to: "erp#index"
    get "olist", to: "olist#show"
    post "olist/authorize", to: "olist#authorize"
    delete "olist", to: "olist#destroy"
    post "olist/sync", to: "olist#sync"
    get "olist/sync_runs", to: "olist#sync_runs"
    get "catalog_products/sku_search", to: "catalog_products#sku_search"
    get "catalog_products/kit_parts", to: "catalog_products#kit_parts"
    get "catalog_products/erp/:erp_id", to: "catalog_products#by_erp"
    resources :catalog_products, only: [ :index, :show, :create, :update, :destroy ]
    post "catalog_products/:id/generate", to: "catalog_products#generate"
    post "catalog_products/:id/titles", to: "catalog_products#titles"
    post "catalog_products/:id/reimport", to: "catalog_products#reimport"
    post "catalog_products/:id/erp_edit", to: "catalog_products#erp_edit"
    get "catalog_products/:id/stock_movements", to: "catalog_products#stock_movements"
    post "catalog_products/:id/stock_movements", to: "catalog_products#create_stock_movement"
    patch "catalog_products/:id/stock_control", to: "catalog_products#stock_control"
    get "catalog_products/:id/erp_export", to: "catalog_products#erp_export_preview"
    post "catalog_products/:id/erp_export", to: "catalog_products#erp_export"
    post "catalog_products/:id/reset_override", to: "catalog_products#reset_override"
    post "catalog_products/:id/images", to: "catalog_products#generate_images"
    post "catalog_products/:id/images/estimate", to: "catalog_products#estimate_images"
    post "catalog_products/:id/images/notes", to: "catalog_products#image_notes"
    post "catalog_products/:id/images/order", to: "catalog_products#order_images"
    post "catalog_products/:id/references/swap", to: "catalog_products#swap_references"
    patch "catalog_product_assets/:id", to: "catalog_products#move_reference"
    post "catalog_product_assets/:id/review", to: "catalog_products#review_image"
    post "catalog_product_assets/:id/regenerate", to: "catalog_products#regenerate_image"
    post "catalog_product_assets/:id/art", to: "catalog_products#edit_art"
    post "catalog_products/:id/photos", to: "catalog_products#add_photo"
    post "catalog_products/:id/assets", to: "catalog_products#add_asset"
    get "catalog_product_assets/:id", to: "catalog_products#asset"
    get "asset_img/:token", to: "asset_images#show", constraints: { token: /[^\/]+/ } # link assinado da foto (sem login)
    delete "catalog_product_assets/:id", to: "catalog_products#remove_asset"
    # Anunciar / Publicar (30/11/2026)
    get "catalog_products/:id/publication", to: "catalog_publications#for_product"
    post "catalog_products/:id/publication", to: "catalog_publications#create"
    get "catalog_publications/:id", to: "catalog_publications#show"
    patch "catalog_publications/:id", to: "catalog_publications#update"
    get "catalog_publications/:id/categories", to: "catalog_publications#categories"
    post "catalog_publications/:id/category", to: "catalog_publications#category"
    post "catalog_publications/:id/titles", to: "catalog_publications#titles"
    get "catalog_publications/:id/sheet", to: "catalog_publications#sheet"
    post "catalog_publications/:id/sheet", to: "catalog_publications#upload_sheet"
    post "catalog_publications/:id/validate", to: "catalog_publications#validate"
    post "catalog_publications/:id/stock", to: "catalog_publications#stock"
    post "catalog_publications/:id/accounts", to: "catalog_publications#add_account"
    delete "catalog_publications/:id/accounts", to: "catalog_publications#remove_account"
    post "catalog_publications/:id/publish_all", to: "catalog_publications#publish_all"
    post "catalog_publications/:id/photo_order", to: "catalog_publications#photo_order"
    post "catalog_publications/:id/spec_fill", to: "catalog_publications#spec_fill"
    post "catalog_publications/:id/publish", to: "catalog_publications#publish"
    get "olist/products", to: "olist_products#index"
    post "olist/products/remove", to: "olist_products#remove"
    post "olist/products/restore", to: "olist_products#restore"
    get "olist/products/:id", to: "olist_products#show"
    patch "olist/products/:id/price", to: "olist_products#update_price"
    post "olist/products/:id/stock", to: "olist_products#adjust_stock"
    get "olist/changes", to: "olist_products#changes"

    post "sync", to: "sync#create"
    get "sync/runs", to: "sync#runs"

    # Leituras do painel (SPEC 10), sempre com ?account_id= (concern CurrentAccount).
    get "painel", to: "painel#show"
    get "items", to: "items#index"
    get "items/catalog", to: "items#catalog"
    get "items/bulk_edit", to: "items#bulk_edit"
    get "items/delete_preview", to: "items#delete_preview"
    post "items/bulk_delete", to: "items#bulk_delete"
    get "items/:item_id/title", to: "item_edits#title"
    post "items/:item_id/title/suggest", to: "item_edits#suggest_title"
    post "items/:item_id/title", to: "item_edits#publish_title"
    get "items/:item_id/model", to: "item_edits#model"
    post "items/:item_id/model/suggest", to: "item_edits#suggest_model"
    post "items/:item_id/model", to: "item_edits#publish_model"
    get "items/:item_id/description", to: "item_edits#item_description"
    post "items/:item_id/description/suggest", to: "item_edits#suggest_description"
    post "items/:item_id/description", to: "item_edits#publish_description"
    get "items/:item_id/specs", to: "item_edits#specs"
    post "items/:item_id/specs/suggest", to: "item_edits#suggest_specs"
    post "items/:item_id/specs", to: "item_edits#publish_specs"
    post "items/:item_id/suggestion_acks", to: "item_edits#ack"
    post "items/:item_id/price", to: "item_edits#publish_price"
    get "items/:item_id/variations", to: "item_edits#variations"
    get "items/:item_id/photos", to: "photo_jobs#index"
    post "items/:item_id/photos", to: "photo_jobs#create"
    post "items/:item_id/replicate", to: "item_replications#create"
    get "photo_jobs/:id/download", to: "photo_jobs#download"
    get "photo_images/:id", to: "photo_jobs#image"
    patch "photo_images/:id", to: "photo_jobs#approve"
    delete "photo_images/:id", to: "photo_jobs#reject"
    post "photo_images/:id/replace", to: "photo_jobs#replace"
    post "photo_jobs/:id/publish", to: "photo_jobs#publish"
    post "photo_jobs/:id/add_photo", to: "photo_jobs#add_photo"
    post "photo_jobs/:id/check_cover", to: "photo_jobs#check_cover"
    get "items/:id/ai-plan", to: "ai_plans#show"
    post "items/:id/ai-plan", to: "ai_plans#create", as: :item_ai_plan
    delete "items/:id/ai-plan", to: "ai_plans#destroy"
    get "ads", to: "ads#index"
    get "ads/items", to: "ads#items"
    get "ads/analysis", to: "ads#analysis"
    get "ads/diagnosis", to: "ads#diagnosis"
    post "ads/decisions", to: "ads#decide"
    delete "ads/decisions/:id", to: "ads#undecide"
    patch "ads/decisions/:id", to: "ads#review"
    post "ads/sync", to: "ads#sync"
    get "attention", to: "attention#show"
    get "messages", to: "messages#index"
    post "messages/:pack_id/send", to: "messages#send_message"
    delete "messages/:pack_id", to: "messages#destroy"
    get "questions", to: "questions#index"
    post "questions/:id/answer", to: "questions#answer"
    delete "questions/:id", to: "questions#destroy"
    post "questions/:id/suggest", to: "questions#suggest"
    get "question_templates", to: "questions#templates"
    post "question_templates", to: "questions#create_template"
    patch "question_templates/:id", to: "questions#update_template"
    delete "question_templates/:id", to: "questions#destroy_template"
    get "claims", to: "claims#index"
    get "finance", to: "finance#show"
    get "finance/repasses", to: "finance#repasses"
    get "stock/depot", to: "stock#depot"
    get "stock/full", to: "stock#full"
    post "stock/full/sync", to: "stock#sync_full"
    # "Montar envio Full" (16/12/2026): sugestão por variação e planilhas (envio / lista de compra)
    post "full_plan", to: "full_plans#create"
    post "full_plan/sheet", to: "full_plans#sheet"
    get "full_plan/search", to: "full_plans#search"
    get "full_plan/candidates", to: "full_plans#candidates"
    get "finance/fixed_expenses", to: "fixed_expenses#index"
    post "finance/fixed_expenses", to: "fixed_expenses#create"
    post "finance/fixed_expenses/copy", to: "fixed_expenses#copy"
    patch "finance/fixed_expenses/:id", to: "fixed_expenses#update"
    delete "finance/fixed_expenses/:id", to: "fixed_expenses#destroy"
    get "finance/entries", to: "finance_entries#index"
    post "finance/entries", to: "finance_entries#create"
    patch "finance/entries/:id", to: "finance_entries#update"
    delete "finance/entries/:id", to: "finance_entries#destroy"
    get "claims/returns", to: "claims#returns"
    get "claims/contests", to: "claims#contests"
    patch "claims/:id/contest", to: "claims#contest"
    post "claims/:id/contest/ai", to: "claims#contest_ai"
    get "claims/:id", to: "claims#show"
    post "claims/:id/resolve", to: "claims#resolve"
    get "claims/:id/partial_refund_offers", to: "claims#partial_refund_offers"
    get "claims/:id/return_cost", to: "claims#return_cost"
    post "claims/:id/reply", to: "claims#reply"
    post "claims/:id/refresh", to: "claims#refresh"
    get "claims/:id/actions", to: "claims#actions"
    post "claims/:id/return_invoice_declared", to: "claims#declare_return_invoice"
    delete "claims/:id/return_invoice_declared", to: "claims#undeclare_return_invoice"
    get "promotions", to: "promotions#index"
    get "promotions/export", to: "promotions#export"
    post "promotions/sync", to: "promotions#sync"
    get "promotions/items/:item_id", to: "promotions#show", as: :promotion_item
    patch "promotions/items/:item_id/settings", to: "promotions#update_settings"
    patch "promotions/items/:item_id/automation", to: "promotions#update_automation"
    patch "promotions/items/:item_id/review_dismissed", to: "promotions#update_review_dismissed"
    post "promotions/items/:item_id/apply", to: "promotions#apply"
    post "promotions/items/:item_id/leave", to: "promotions#leave"
    post "promotions/items/:item_id/cost_resolved", to: "promotions#cost_resolved"
    post "promotions/items/:item_id/no_promo_apply", to: "promotions#no_promo_apply"
    post "sales/erp_invoices/preview", to: "erp_invoices#preview"
    post "sales/erp_invoices", to: "erp_invoices#create"
    get "stock_sync", to: "stock_syncs#show"
    patch "stock_sync", to: "stock_syncs#update"
    post "stock_sync/run", to: "stock_syncs#run"
    get "price_calculator/context", to: "price_calculator#context"
    get "price_calculator/search", to: "price_calculator#search"
    get "price_calculator/prefill", to: "price_calculator#prefill"
    get "price_calculator/categories", to: "price_calculator#categories"
    post "price_calculator/quote", to: "price_calculator#quote"
    post "promotions/apply_best", to: "promotions#apply_best"
    get "promotions/actions", to: "promotions#actions"
    get "promotions/overview", to: "promotions#overview"
    post "promotions/catalog_checks/:id/dismiss", to: "promotions#dismiss_catalog_check"
    get "promotions/runs", to: "promotions#runs"
    post "promotions/runs", to: "promotions#simulate"
    get "promotions/runs/:id", to: "promotions#run"
    get "promotions/runs/:id/export", to: "promotions#run_export"
    get "sales", to: "sales#index"
    post "sales/sync", to: "sales#sync"
    get "sales/:id", to: "sales#show", as: :sale
    get "abc", to: "abc#index"
    get "abc/items/:id", to: "abc#show", as: :abc_item
  end
end
