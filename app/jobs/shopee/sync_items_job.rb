module Shopee
  # Lê os anúncios de uma loja Shopee (ao conectar, pelo botão e a cada 6 horas).
  class SyncItemsJob < ApplicationJob
    queue_as :default

    def perform(shop_id)
      shop = ShopeeShop.find_by(id: shop_id)
      return unless shop && shop.status == "active" && Shopee::Client.configured?

      Shopee::SyncItems.call(shop)
    rescue Shopee::Client::Error => e
      Rails.logger.warn("Shopee::SyncItemsJob #{shop_id}: #{e.message}")
    end
  end
end
