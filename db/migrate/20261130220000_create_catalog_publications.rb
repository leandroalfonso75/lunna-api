# "Anunciar / Publicar" (30/11/2026): rascunho e resultado da publicação de um produto do Lunna num canal de venda
# (hoje só o Mercado Livre). data = o que o usuário preencheu (anúncios, envio, garantia, promoção...); results = o que
# aconteceu em cada anúncio (códigos MLB, erros), para repetir sem duplicar.
class CreateCatalogPublications < ActiveRecord::Migration[8.1]
  def change
    create_table :catalog_publications do |t|
      t.uuid :company_id, null: false
      t.bigint :catalog_product_id, null: false
      t.string :channel, null: false, default: "mercado_livre"
      t.uuid :ml_account_id
      t.string :status, null: false, default: "rascunho"
      t.jsonb :data, null: false, default: {}
      t.jsonb :results, null: false, default: {}
      t.jsonb :promotion_result, null: false, default: {}
      t.uuid :created_by_id
      t.uuid :published_by_id
      t.datetime :published_at
      t.timestamps
    end
    add_index :catalog_publications, [ :catalog_product_id, :channel ]
    add_index :catalog_publications, :company_id
    add_foreign_key :catalog_publications, :companies, on_delete: :cascade
    add_foreign_key :catalog_publications, :catalog_products, on_delete: :cascade
    add_foreign_key :catalog_publications, :ml_accounts, on_delete: :nullify
    add_foreign_key :catalog_publications, :users, column: :created_by_id, on_delete: :nullify
    add_foreign_key :catalog_publications, :users, column: :published_by_id, on_delete: :nullify
  end
end
