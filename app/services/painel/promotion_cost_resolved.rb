# "Resolvido, aplicar promoção" para anúncio que estava sem custo (pedido do usuário em 09/12/2026): relê o anúncio (o
# custo vem do ERP pela sincronização, que leva até uns 3 minutos) e, com o custo, aplica a melhor oferta pela regra geral
# e pelos limites do anúncio. Sem o custo, avisa e não tenta. => { item_id:, ok:, message: }
module Painel
  class PromotionCostResolved
    NO_COST = "O custo deste anúncio ainda não chegou do ERP. Depois de informar o custo no ERP, aguarde até 3 minutos e tente de novo.".freeze

    def self.call(account, item_id, user) = new(account, item_id, user).call

    def initialize(account, item_id, user)
      @account = account
      @item_id = item_id
      @user = user
    end

    def call
      ev = PromotionsQuery.evaluate_item(@account, @item_id)
      return out(false, NO_COST) if ev[:row][:cost].nil?

      best = ev[:best]
      return out(true, "Custo recebido. Nenhuma promoção cabe nas regras agora; o Lunna tenta de novo na próxima rodada.") if best.nil?
      return out(true, "Custo recebido. O anúncio já está na melhor promoção pela regra.") if best[:as_is]

      result = PromotionActions.apply(@account, @item_id, user: @user, source: "tela")
      out(result.ok, result.message)
    rescue ActiveRecord::RecordNotFound
      out(false, "Anúncio não encontrado.")
    end

    private

    def out(ok, message) = { item_id: @item_id, ok: ok, message: message }
  end
end
