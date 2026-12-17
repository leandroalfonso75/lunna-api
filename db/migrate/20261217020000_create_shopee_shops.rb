# Conector Shopee (17/12/2026): credenciais do app do Lunna na Shopee Open Platform (Painel do Lunna) e as lojas
# conectadas de cada empresa, com os anúncios lidos da Shopee (só leitura).
class CreateShopeeShops < ActiveRecord::Migration[8.1]
  def change
    add_column :platform_settings, :shopee_partner_id, :string
    add_column :platform_settings, :shopee_partner_key, :text
    add_column :platform_settings, :shopee_env, :string, null: false, default: "sandbox"

    create_table :shopee_oauth_states, id: false do |t|
      t.string :state, primary_key: true
      t.references :company, type: :uuid, null: false, foreign_key: true
      t.references :user, type: :uuid, null: false, foreign_key: true
      t.datetime :created_at, null: false
    end

    create_table :shopee_shops, id: :uuid do |t|
      t.references :company, type: :uuid, null: false, foreign_key: true
      t.references :connected_by_user, type: :uuid, foreign_key: { to_table: :users }
      t.bigint :shop_id, null: false
      t.string :shop_name
      t.string :region
      t.string :env, null: false, default: "sandbox"
      t.string :status, null: false, default: "active" # active | reauth_required
      t.text :access_token
      t.text :refresh_token
      t.datetime :expires_at
      t.datetime :refresh_expires_at
      t.datetime :items_synced_at
      t.string :last_error
      t.timestamps
    end
    add_index :shopee_shops, [ :company_id, :shop_id ], unique: true

    create_table :shopee_items, id: false do |t|
      t.references :shopee_shop, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.bigint :item_id, null: false
      t.string :name
      t.string :sku
      t.string :status
      t.decimal :price, precision: 12, scale: 2
      t.decimal :original_price, precision: 12, scale: 2
      t.integer :stock
      t.integer :category_id
      t.string :image_url
      t.boolean :has_model, null: false, default: false
      t.datetime :updated_at_shopee
      t.timestamps
    end
    add_index :shopee_items, [ :shopee_shop_id, :item_id ], unique: true
  end
end
