# IA única do Lunna (10/12/2026, decisão do dono): uma chave da OpenRouter e os modelos ficam só no Painel do Lunna
# (`platform_settings`, uma linha). As colunas de IA de `companies` deixam de ser usadas, mas não são apagadas.
# `ai_usages`: cada chamada paga de texto/visão com a empresa que usou e o custo real (fotos seguem nas tabelas delas).
class CreatePlatformAi < ActiveRecord::Migration[8.1]
  def change
    create_table :platform_settings do |t|
      t.text :openrouter_api_key
      t.string :ai_text_model, null: false, default: "anthropic/claude-sonnet-5"
      t.string :ai_vision_model
      t.string :ai_image_model, null: false, default: "google/gemini-3-pro-image"
      t.string :ai_alert_model
      t.string :ai_alert_message
      t.datetime :ai_alert_at
      t.string :updated_by_email
      t.timestamps
    end

    create_table :ai_usages do |t|
      t.references :company, type: :uuid, foreign_key: { on_delete: :cascade }, null: true
      t.string :feature, null: false
      t.string :model, null: false
      t.integer :prompt_tokens
      t.integer :completion_tokens
      t.decimal :cost_usd, precision: 12, scale: 6
      t.boolean :ok, null: false, default: true
      t.datetime :created_at, null: false
    end
    add_index :ai_usages, [ :company_id, :created_at ]

    # Para a IA não parar na publicação: a chave e o modelo de texto da empresa do administrador do Lunna (a que já
    # funcionava) viram os da plataforma. Depois, tudo se ajusta no Painel do Lunna › Inteligência artificial.
    reversible { |dir| dir.up { seed_from_platform_admin_company } }
  end

  private

  def seed_from_platform_admin_company
    company_id = select_value("SELECT company_id FROM users WHERE platform_admin = TRUE ORDER BY created_at LIMIT 1")
    company = company_id && Company.find_by(id: company_id)
    key = company&.openrouter_api_key.presence || Company.where.not(openrouter_api_key: nil).order(:created_at).first&.openrouter_api_key
    PlatformSetting.reset_column_information
    PlatformSetting.create!(openrouter_api_key: key, updated_by_email: "migracao")
  rescue StandardError => e
    say "IA da plataforma: chave não copiada (#{e.class}); cadastre no Painel do Lunna."
  end
end
