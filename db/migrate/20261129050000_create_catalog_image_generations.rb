# Fotos do "Criar Produto com IA" (29/11/2026): fotos geradas ficam em catalog_product_assets aguardando aprovação, e
# cada chamada paga à IA fica registrada (base para cobrar por imagem quando o Lunna for vendido a outras lojas).
class CreateCatalogImageGenerations < ActiveRecord::Migration[8.1]
  def change
    change_table :catalog_product_assets do |t|
      t.string :origin                       # real (anexada/importada) | recorte | ia
      t.string :review_status                # pendente | aprovada | reprovada (só fotos geradas)
      t.string :scene                        # cena da sequência da galeria
      t.jsonb :check, null: false, default: {}
      t.bigint :source_asset_id              # foto real usada
    end

    create_table :catalog_image_generations do |t|
      t.references :company, type: :uuid, null: false, foreign_key: true
      t.references :user, type: :uuid, foreign_key: true
      t.references :catalog_product, foreign_key: { on_delete: :nullify }
      t.bigint :asset_id
      t.string :variation_key
      t.string :purpose, null: false          # cena | conferencia
      t.string :scene
      t.string :model, null: false
      t.string :key_source, null: false       # platform | company
      t.string :status, null: false           # gerada | aprovada | descartada | reprovada | falhou | conferida
      t.integer :attempt, null: false, default: 1
      t.decimal :cost_usd, precision: 12, scale: 6
      t.string :error
      t.timestamps
      t.index %i[company_id created_at]
    end

    add_column :catalog_products, :images_job, :jsonb, null: false, default: {}
    add_column :companies, :catalog_image_model, :string
    add_column :companies, :catalog_image_check_model, :string
    add_column :companies, :image_key_source, :string, null: false, default: "platform"
    add_column :companies, :image_daily_limit, :integer, null: false, default: 60
  end
end
