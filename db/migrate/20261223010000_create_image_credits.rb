# Créditos para imagens com IA (22/12/2026, decisões do dono): o cliente compra pacotes (ou ganha com a assinatura e no
# teste); cada imagem gerada pela IA gasta 1 crédito (inclusive as reprovadas pela conferência e as refeitas); só falha
# técnica devolve. Cada entrada é um lote que vence em 12 meses; o uso gasta primeiro o lote que vence antes.
class CreateImageCredits < ActiveRecord::Migration[8.1]
  PACKAGES = [ { credits: 10, price: 17.0 }, { credits: 30, price: 48.0 }, { credits: 50, price: 75.0 }, { credits: 100, price: 145.0 } ].freeze

  def change
    create_table :credit_purchases, id: :uuid do |t|
      t.references :company, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.references :user, type: :uuid, foreign_key: { on_delete: :nullify }
      t.integer :credits, null: false
      t.decimal :amount, precision: 10, scale: 2, null: false
      t.string :billing_type, null: false # PIX ou CREDIT_CARD
      t.string :status, null: false, default: "pendente" # pendente, paga, cancelada, estornada
      t.string :provider_payment_id
      t.string :invoice_url
      t.text :pix_payload
      t.text :pix_image
      t.datetime :pix_expires_at
      t.date :due_date
      t.datetime :paid_at
      t.string :last_status
      t.timestamps
      t.index :provider_payment_id, unique: true, where: "provider_payment_id IS NOT NULL"
    end

    create_table :credit_lots, id: :uuid do |t|
      t.references :company, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.string :source, null: false # compra, assinatura, teste, cortesia
      t.integer :credits, null: false
      t.integer :remaining, null: false
      t.datetime :expires_at, null: false
      t.references :credit_purchase, type: :uuid, foreign_key: { on_delete: :nullify }
      t.string :reference # chave de idempotência (ex.: pagamento do Asaas da assinatura)
      t.string :note
      t.references :created_by, type: :uuid, foreign_key: { to_table: :users, on_delete: :nullify }
      t.timestamps
      t.index [ :company_id, :expires_at ]
      t.index [ :company_id, :reference ], unique: true, where: "reference IS NOT NULL"
    end

    create_table :credit_entries do |t|
      t.references :company, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.string :kind, null: false # entrada, uso, devolucao, vencimento
      t.integer :credits, null: false # + entra, − sai
      t.jsonb :lots, null: false, default: [] # [{ "id" => lote, "qty" => n }] de onde saiu (uso) ou para onde voltou
      t.string :description
      t.string :ref_type
      t.string :ref_id
      t.bigint :refund_of_id
      t.references :user, type: :uuid, foreign_key: { on_delete: :nullify }
      t.timestamps
      t.index [ :company_id, :created_at ]
    end

    add_column :companies, :images_free, :boolean, default: false, null: false

    add_column :platform_settings, :credit_packages, :jsonb, null: false, default: PACKAGES
    add_column :platform_settings, :credit_monthly, :integer, null: false, default: 20
    add_column :platform_settings, :credit_annual, :integer, null: false, default: 240
    add_column :platform_settings, :credit_trial_monthly, :integer, null: false, default: 5
    add_column :platform_settings, :credit_trial_annual, :integer, null: false, default: 20
    add_column :platform_settings, :credit_validity_months, :integer, null: false, default: 12

    # cortesias de hoje (como as contas do próprio dono): imagens sem cobrança, o custo da OpenRouter continua registrado
    reversible do |dir|
      dir.up do
        execute <<~SQL
          UPDATE companies SET images_free = TRUE
          WHERE id IN (SELECT company_id FROM subscriptions WHERE status = 'courtesy')
        SQL
        # contas que já estão em teste grátis ganham os créditos do teste, como as novas (mensal 5, anual 20)
        execute <<~SQL
          WITH t AS (
            SELECT s.company_id, CASE WHEN s.cycle = 'annual' THEN 20 ELSE 5 END AS qty
            FROM subscriptions s WHERE s.status = 'trialing'
          ), lots AS (
            INSERT INTO credit_lots (id, company_id, source, credits, remaining, expires_at, reference, created_at, updated_at)
            SELECT gen_random_uuid(), company_id, 'teste', qty, qty, NOW() + INTERVAL '12 months', 'teste', NOW(), NOW() FROM t
            RETURNING id, company_id, credits
          )
          INSERT INTO credit_entries (company_id, kind, credits, lots, description, ref_type, ref_id, created_at, updated_at)
          SELECT company_id, 'entrada', credits, jsonb_build_array(jsonb_build_object('id', id, 'qty', credits)),
                 'Teste grátis: ' || credits || ' créditos', 'CreditLot', id::text, NOW(), NOW() FROM lots
        SQL
      end
    end
  end
end
