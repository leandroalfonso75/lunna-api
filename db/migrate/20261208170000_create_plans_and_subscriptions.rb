# Assinaturas do Lunna (08/12/2026): um plano único (preços mensal e anual definidos pelo administrador do Lunna),
# a assinatura de cada empresa, dados do cliente (CPF/CNPJ, telefone, usuário principal), bloqueio manual e a marca de
# administrador do Lunna (painel /admin). As empresas que já existem ficam como cortesia (sem cobrança).
class CreatePlansAndSubscriptions < ActiveRecord::Migration[8.1]
  def up
    create_table :plans do |t|
      t.string :name, null: false
      t.decimal :monthly_price, precision: 10, scale: 2
      t.decimal :annual_price, precision: 10, scale: 2
      t.integer :trial_days, null: false, default: 14
      t.boolean :active, null: false, default: true
      t.timestamps
    end

    create_table :subscriptions, id: :uuid do |t|
      t.references :company, type: :uuid, null: false, foreign_key: { on_delete: :cascade }, index: { unique: true }
      t.references :plan, foreign_key: true
      t.string :cycle, null: false, default: "monthly"
      t.string :status, null: false, default: "trialing"
      t.decimal :price, precision: 10, scale: 2
      t.datetime :trial_ends_at
      t.datetime :current_period_ends_at
      t.datetime :canceled_at
      t.string :provider
      t.string :provider_customer_id
      t.string :provider_subscription_id
      t.text :notes
      t.timestamps
    end

    add_column :companies, :document, :string
    add_column :companies, :phone, :string
    add_column :companies, :owner_user_id, :uuid
    add_column :companies, :blocked_at, :datetime
    add_column :companies, :blocked_reason, :string
    add_index :companies, :document, unique: true, where: "document IS NOT NULL"
    add_foreign_key :companies, :users, column: :owner_user_id, on_delete: :nullify

    add_column :users, :platform_admin, :boolean, null: false, default: false

    execute <<~SQL
      INSERT INTO plans (name, trial_days, active, created_at, updated_at) VALUES ('Lunna', 14, true, now(), now());
      UPDATE companies c SET owner_user_id = (
        SELECT u.id FROM users u WHERE u.company_id = c.id AND u.role = 'admin' ORDER BY u.created_at LIMIT 1);
      INSERT INTO subscriptions (id, company_id, plan_id, cycle, status, notes, created_at, updated_at)
        SELECT gen_random_uuid(), c.id, (SELECT id FROM plans LIMIT 1), 'monthly', 'courtesy',
               'Conta anterior às assinaturas (08/12/2026)', now(), now() FROM companies c;
    SQL
  end

  def down
    remove_column :users, :platform_admin
    remove_foreign_key :companies, column: :owner_user_id
    remove_index :companies, :document
    remove_column :companies, :blocked_reason
    remove_column :companies, :blocked_at
    remove_column :companies, :owner_user_id
    remove_column :companies, :phone
    remove_column :companies, :document
    drop_table :subscriptions
    drop_table :plans
  end
end
