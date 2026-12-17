# Loja da Shopee conectada a uma empresa (17/12/2026). Tokens criptografados, como os do Mercado Livre: o de acesso vale
# ~4 horas e o de renovação ~30 dias (Shopee::OAuth.refresh! renova antes de vencer).
class ShopeeShop < ApplicationRecord
  STATUSES = %w[active reauth_required].freeze

  belongs_to :company
  belongs_to :connected_by_user, class_name: "User", optional: true
  has_many :shopee_items, dependent: :delete_all

  encrypts :access_token, :refresh_token

  def label = shop_name.presence || "Loja #{shop_id}"
  def reauth_required? = status == "reauth_required"

  def payload
    { id: id, shop_id: shop_id, name: label, region: region, env: env, status: status,
      items: shopee_items.count, items_synced_at: items_synced_at, last_error: last_error, connected_at: created_at }
  end
end
