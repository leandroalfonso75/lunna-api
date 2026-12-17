# State de uso único do OAuth da Shopee (mesma regra do Mercado Livre): a Shopee não devolve "state", então ele vai
# dentro do endereço de retorno; o callback repassa ao front e o usuário logado termina a conexão.
class ShopeeOauthState < ApplicationRecord
  self.primary_key = "state"
  TTL = 1.hour

  belongs_to :company
  belongs_to :user

  scope :expired, -> { where("created_at < ?", TTL.ago) }
end
