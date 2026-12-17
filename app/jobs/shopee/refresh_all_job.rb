module Shopee
  # Renova os tokens que estão para vencer (o de acesso dura ~4 h) e relê os anúncios de cada loja ativa.
  class RefreshAllJob < ApplicationJob
    queue_as :default

    # mode "items": também relê os anúncios de cada loja
    def perform(mode = "refresh")
      sync_items = mode.to_s == "items"
      return unless Shopee::Client.configured?

      ShopeeShop.where(status: "active").find_each do |shop|
        Shopee::OAuth.refresh!(shop)
        Shopee::SyncItemsJob.perform_later(shop.id) if sync_items
      rescue Shopee::Client::Error => e
        Rails.logger.warn("Shopee::RefreshAllJob #{shop.shop_id}: #{e.message}")
      end
    end
  end
end
