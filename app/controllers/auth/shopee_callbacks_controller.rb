# GET /auth/shopee/callback (público, 17/12/2026) — só repassa code, shop_id e state ao front, que termina a conexão
# logado em POST /api/shopee_shops/connect (o mesmo desenho do Mercado Livre).
module Auth
  class ShopeeCallbacksController < ApplicationController
    skip_before_action :authenticate!

    def show
      if params[:code].blank? || params[:shop_id].blank? || params[:state].blank?
        return redirect_to("#{ENV.fetch('FRONT_URL')}/configuracoes?aba=contas&shopee=link_invalido", allow_other_host: true)
      end

      query = URI.encode_www_form(aba: "contas", shopee_code: params[:code], shop_id: params[:shop_id], state: params[:state])
      redirect_to "#{ENV.fetch('FRONT_URL')}/configuracoes?#{query}", allow_other_host: true
    end
  end
end
