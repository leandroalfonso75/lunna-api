# "Anunciar / Publicar" (30/11/2026): promoção dos anúncios recém-publicados. Anúncio ainda em revisão no ML fica para a
# próxima tentativa (a cada 10 minutos, até 12 vezes).
module Catalog
  class PublicationPromotionJob < ApplicationJob
    queue_as :default
    MAX_ATTEMPTS = 12

    def perform(publication_id, attempt = 1)
      pub = CatalogPublication.find_by(id: publication_id) or return
      client = Catalog::Publishing::MlClientFor.call(pub) or return
      out = Catalog::Publishing::Promotion.call(pub, client: client)
      return unless out["state"] == "waiting"

      if attempt < MAX_ATTEMPTS
        self.class.set(wait: 10.minutes).perform_later(publication_id, attempt + 1)
      else
        pub.update_columns(promotion_result: out.merge("state" => "done", "message" => "Os anúncios não ficaram ativos a tempo; aplique a promoção pela seção Promoções."))
      end
    rescue Ml::OAuth::Error
      nil
    end
  end
end
