class ShopeeItem < ApplicationRecord
  self.primary_key = [ :shopee_shop_id, :item_id ]
  belongs_to :shopee_shop
end
