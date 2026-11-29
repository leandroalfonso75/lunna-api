# Gera as fotos de um produto do "Criar Produto com IA" em segundo plano (Catalog::Images::Generator).
module Catalog
  class GenerateImagesJob < ApplicationJob
    queue_as :default

    def perform(product_id, user_id, options = {})
      product = CatalogProduct.find_by(id: product_id) or return
      Catalog::Images::Generator.new(product, user: User.find_by(id: user_id)).call(options)
    end
  end
end
