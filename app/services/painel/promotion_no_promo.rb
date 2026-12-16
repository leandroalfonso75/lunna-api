module Painel
  # Guia "Sem promoção" (pedido do usuário em 16/12/2026): "Aplicar melhor oferta" e "Aplicar mesmo assim" num anúncio
  # sem promoção e, se pedido, nas outras variações do produto que também estão sem. Cada anúncio é avaliado de novo
  # pelos seus limites: a melhor oferta que cabe; no "mesmo assim", sem nenhuma que caiba, a melhor barrada (a mesma do
  # "Para revisar"), registrada no Histórico como aplicada ferindo a regra. Anúncio que já entrou numa promoção é pulado.
  class PromotionNoPromo
    MODES = %w[best force].freeze

    def self.apply(account, item_ids, mode:, user: nil)
      mode = MODES.include?(mode.to_s) ? mode.to_s : "best"
      item_ids.map { |id| apply_one(account, id, mode, user) }
    end

    def self.apply_one(account, item_id, mode, user)
      ev = PromotionsQuery.evaluate_item(account, item_id)
      return result(item_id, false, "Já está numa promoção; nada mudou.") if ev[:current]

      target = nil
      if ev[:best].nil?
        blocked = ev[:row].dig(:no_promo, :blocked)
        unless mode == "force" && blocked
          return result(item_id, false, mode == "force" ? "Nenhuma oferta pode ser aplicada neste anúncio." : "Nenhuma oferta cabe nos limites deste anúncio.")
        end

        target = { promotion_id: blocked[:promotion_id], promotion_type: blocked[:type],
                   action: blocked[:action] == "editar_preco" ? "editar_preco" : "aderir", force: true }
      end
      res = PromotionActions.apply(account, item_id, user: user, target: target)
      result(item_id, res.ok, res.message)
    rescue ActiveRecord::RecordNotFound
      result(item_id, false, "Anúncio não encontrado.")
    rescue StandardError => e
      Rails.logger.error("PromotionNoPromo #{item_id}: #{e.class}: #{e.message}")
      result(item_id, false, "Não foi possível aplicar agora: #{e.message.truncate(120)}")
    end

    def self.result(item_id, ok, message) = { item_id: item_id, ok: ok, message: message }
  end
end
