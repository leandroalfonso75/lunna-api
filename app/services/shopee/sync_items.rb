module Shopee
  # Anúncios da loja Shopee (só leitura, 17/12/2026): lista todos os ids (ativos e desativados) e lê os dados básicos
  # em lotes de 50. Guarda nome, SKU, situação, preço, estoque, categoria e a primeira imagem.
  class SyncItems
    PAGE = 100
    BATCH = 50
    MAX_ITEMS = 20_000

    def self.call(shop, client: Shopee::Client.new) = new(shop, client).call

    def initialize(shop, client)
      @shop = shop
      @client = client
    end

    def call
      Shopee::OAuth.refresh!(@shop, client: @client)
      Shopee::OAuth.refresh_info!(@shop, client: @client)
      ids = item_ids
      now = Time.current
      ids.each_slice(BATCH) do |slice|
        list = Array(@client.item_base_info(@shop, slice).dig("response", "item_list"))
        rows = list.map { |it| row(it, now) }
        ShopeeItem.upsert_all(rows, unique_by: %i[shopee_shop_id item_id]) if rows.any?
      end
      @shop.shopee_items.where.not(item_id: ids).delete_all
      @shop.update!(items_synced_at: now, last_error: nil)
      ids.size
    rescue Shopee::Client::Error => e
      @shop.update!(last_error: e.message.truncate(250))
      raise
    end

    private

    def item_ids
      ids = []
      offset = 0
      loop do
        resp = @client.item_list(@shop, offset: offset, page_size: PAGE)["response"].to_h
        ids.concat(Array(resp["item"]).map { |i| i["item_id"].to_i })
        break unless resp["has_next_page"] && ids.size < MAX_ITEMS

        offset = resp["next_offset"].to_i
      end
      ids.uniq
    end

    def row(it, now)
      price = Array(it["price_info"]).first.to_h
      stock = it.dig("stock_info_v2", "summary_info", "total_available_stock") || Array(it["stock_info"]).first.to_h["current_stock"]
      {
        shopee_shop_id: @shop.id, item_id: it["item_id"].to_i, name: it["item_name"].to_s.truncate(255), sku: it["item_sku"].presence,
        status: it["item_status"], price: price["current_price"], original_price: price["original_price"], stock: stock,
        category_id: it["category_id"], image_url: Array(it.dig("image", "image_url_list")).first, has_model: !!it["has_model"],
        updated_at_shopee: it["update_time"] && Time.zone.at(it["update_time"].to_i), created_at: now, updated_at: now
      }
    end
  end
end
