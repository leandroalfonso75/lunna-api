# Cobrança pelo Asaas, só cartão de crédito (08/12/2026): teste grátis passa a 7 dias; a assinatura guarda o cartão
# cadastrado (só bandeira e 4 últimos dígitos, nunca o número) e o resultado da última cobrança; billing_events guarda
# cada aviso (webhook) do Asaas uma vez só, pelo id do evento.
class AddAsaasBilling < ActiveRecord::Migration[8.1]
  def up
    change_column_default :plans, :trial_days, from: 14, to: 7
    execute "UPDATE plans SET trial_days = 7 WHERE trial_days = 14"

    add_column :subscriptions, :card_brand, :string
    add_column :subscriptions, :card_last4, :string
    add_column :subscriptions, :last_payment_status, :string
    add_column :subscriptions, :last_payment_error, :string
    add_column :subscriptions, :last_payment_at, :datetime
    add_index :subscriptions, :provider_subscription_id, unique: true, where: "provider_subscription_id IS NOT NULL"

    create_table :billing_events do |t|
      t.string :provider, null: false, default: "asaas"
      t.string :provider_event_id, null: false
      t.string :event, null: false
      t.jsonb :payload, null: false, default: {}
      t.uuid :subscription_id
      t.datetime :processed_at
      t.string :error
      t.timestamps
    end
    add_index :billing_events, [ :provider, :provider_event_id ], unique: true
  end

  def down
    drop_table :billing_events
    remove_index :subscriptions, :provider_subscription_id
    remove_column :subscriptions, :last_payment_at
    remove_column :subscriptions, :last_payment_error
    remove_column :subscriptions, :last_payment_status
    remove_column :subscriptions, :card_last4
    remove_column :subscriptions, :card_brand
    change_column_default :plans, :trial_days, from: 7, to: 14
  end
end
