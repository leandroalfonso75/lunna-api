# "Anunciar / Publicar" (30/11/2026): publica os anúncios do rascunho no Mercado Livre (só depois do clique em Publicar
# com confirmação). A promoção segue as regras da seção Promoções (gravadas pelo Publisher em cada anúncio).
module Catalog
  class PublishJob < ApplicationJob
    queue_as :default

    def perform(publication_id)
      pub = CatalogPublication.find_by(id: publication_id) or return
      client = Catalog::Publishing::MlClientFor.call(pub)
      return pub.update!(status: "erro", results: pub.results.merge("_error" => "Conta do Mercado Livre não encontrada.")) unless client

      Catalog::Publishing::Publisher.call(pub, client: client)
    rescue Ml::OAuth::Error => e
      pub&.update!(status: "erro", results: pub.results.merge("_error" => "A conta do Mercado Livre precisa ser autorizada de novo (#{e.message.first(120)})."))
    end
  end
end
