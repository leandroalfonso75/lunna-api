# Lojas Shopee da empresa (17/12/2026).
# GET    /api/shopee_shops                   → lojas conectadas e se o app da Shopee está configurado
# POST   /api/shopee_shops/authorize (admin) → {url} da Shopee para autorizar a loja
# POST   /api/shopee_shops/connect (admin)   → {code, shop_id, state} → conecta e lê os anúncios (em fila)
# POST   /api/shopee_shops/:id/sync (admin)  → lê de novo os anúncios (em fila)
# GET    /api/shopee_shops/:id/items?q=&page= → anúncios lidos da Shopee
# DELETE /api/shopee_shops/:id (admin)       → desconecta a loja (apaga os dados dela no Lunna; nada muda na Shopee)
class ShopeeShopsController < ApplicationController
  before_action :require_admin!, only: %i[authorize connect sync destroy]
  PER_PAGE = 50

  def index
    render json: { configured: Shopee::Client.configured?, env: Shopee::Client.credentials[:env],
                   shops: Current.company.shopee_shops.order(:created_at).map(&:payload) }
  end

  def authorize
    return render_errors([ "O app da Shopee ainda não foi configurado no Painel do Lunna." ], status: :unprocessable_content) unless Shopee::Client.configured?

    ShopeeOauthState.expired.delete_all
    state = ShopeeOauthState.create!(state: SecureRandom.uuid, company: Current.company, user: Current.user)
    render json: { url: Shopee::Client.new.authorize_url(Shopee::OAuth.redirect_uri(state.state)) }
  end

  def connect
    state = ShopeeOauthState.find_by(state: params[:state].to_s)
    if state.nil? || state.created_at < ShopeeOauthState::TTL.ago
      return render_errors([ "Autorização expirada. Tente conectar de novo." ], status: :unprocessable_content)
    end
    unless state.company_id == Current.company.id && state.user_id == Current.user.id
      return render_errors([ "Essa autorização foi iniciada por outro usuário. Gere um novo link de conexão." ], status: :forbidden)
    end

    state.destroy!
    shop = Shopee::OAuth.connect!(company: Current.company, user: Current.user, code: params.require(:code), shop_id: params.require(:shop_id))
    Shopee::SyncItemsJob.perform_later(shop.id)
    render json: { shop: shop.payload }
  rescue Shopee::Client::Error => e
    Rails.logger.error("Shopee connect: #{e.message}")
    render_errors([ "A Shopee recusou a conexão: #{e.message.truncate(200)}" ], status: :unprocessable_content)
  end

  def sync
    shop = Current.company.shopee_shops.find(params[:id])
    Shopee::SyncItemsJob.perform_later(shop.id)
    render json: { queued: true }, status: :accepted
  end

  def items
    shop = Current.company.shopee_shops.find(params[:id])
    scope = shop.shopee_items.order(Arel.sql("status = 'NORMAL' DESC"), :name)
    if (q = params[:q].to_s.strip.presence)
      like = "%#{ActiveRecord::Base.sanitize_sql_like(q)}%"
      scope = scope.where("name ILIKE :q OR sku ILIKE :q OR item_id::text = :id", q: like, id: q)
    end
    page = [ params[:page].to_i, 1 ].max
    render json: {
      shop: shop.payload, total: scope.count, page: page, per_page: PER_PAGE,
      items: scope.offset((page - 1) * PER_PAGE).limit(PER_PAGE).map do |i|
        i.attributes.slice("item_id", "name", "sku", "status", "stock", "category_id", "image_url", "has_model")
         .merge("price" => i.price&.to_f, "original_price" => i.original_price&.to_f)
      end
    }
  end

  def destroy
    Current.company.shopee_shops.find(params[:id]).destroy!
    head :no_content
  end
end
