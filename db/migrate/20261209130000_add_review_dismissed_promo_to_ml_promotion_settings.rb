# "Ciente, nada a ser feito" vale enquanto o anúncio seguir na MESMA promoção (pedido do usuário em 09/12/2026): guarda a
# promoção de quando foi marcado (tipo:id:fim, ou "sem_promocao"); mudou a promoção, a marca sai e o anúncio pode voltar.
class AddReviewDismissedPromoToMlPromotionSettings < ActiveRecord::Migration[8.1]
  def change
    add_column :ml_promotion_settings, :review_dismissed_promo, :string
  end
end
