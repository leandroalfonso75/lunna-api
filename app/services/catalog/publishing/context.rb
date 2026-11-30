# "Anunciar / Publicar" (30/11/2026): o que a publicação precisa saber do produto, lido uma vez — variações (slots),
# fotos de cada variação na ordem da galeria (capa primeiro), estoque e custo vindos do Lunna (kit: o componente que
# acaba primeiro, dividido pela quantidade usada) e as contas do canal.
module Catalog
  module Publishing
    class Context
      MAX_PICTURES = 10 # por variação (o ML aceita até 10 por variação e 12 por anúncio na maioria das categorias)

      attr_reader :product, :company

      def initialize(product)
        @product = product
        @company = product.company
      end

      def slots = @slots ||= CatalogPublication.slots(product)
      def variations? = slots.first[:key] != CatalogPublication::SIMPLE_SLOT

      # fotos que podem ir ao anúncio: as aprovadas (ou enviadas pelo usuário / vindas do ERP), na ordem da galeria
      def photos
        @photos ||= product.assets.select { |a| a.kind == "foto" && (a.review_status.nil? || a.review_status == "aprovada") }
                           .sort_by { |a| [ a.position.to_i, a.id ] }
      end

      # fotos de uma variação: as dela primeiro, depois as gerais do produto
      def photos_for(slot_key)
        own = slot_key == CatalogPublication::SIMPLE_SLOT ? [] : photos.select { |a| a.variation_key == slot_key }
        (own + photos.select { |a| a.variation_key.nil? }).first(MAX_PICTURES)
      end

      def stock_info
        @stock_info ||= begin
          Erp::CatalogStock.call(company, product)
        rescue StandardError => e
          Rails.logger.warn("[publicar] estoque do ERP indisponível: #{e.class}: #{e.message}")
          { variations: {} }
        end
      end

      # estoque do Lunna: o do ERP (cópia sincronizada) quando o SKU existe lá ou a variação é kit (componente que acaba
      # primeiro); senão o estoque inicial cadastrado no produto do Lunna
      def stock_for(slot_key)
        if slot_key == CatalogPublication::SIMPLE_SLOT
          erp = product.kind == "kit" || in_erp?(product.sku) ? stock_info[:stock] : nil
          erp.nil? ? product.initial_stock&.to_f : erp
        else
          v = product.variations.find { |x| x["key"] == slot_key } || {}
          erp = v["kit"] || in_erp?(v["sku"]) ? stock_info.dig(:variations, slot_key, :stock) : nil
          erp.nil? ? v["stock"]&.to_f : erp
        end
      end

      def in_erp?(sku)
        @erp_skus ||= company.olist_products.where(sku: slots.map { |s| s[:sku] }.push(product.sku).compact, status: "A").pluck(:sku).to_set
        product.from_erp? || (sku.present? && @erp_skus.include?(sku))
      end

      def cost_for(slot_key)
        erp = slot_key == CatalogPublication::SIMPLE_SLOT ? stock_info[:cost] : stock_info.dig(:variations, slot_key, :cost)
        erp || product.cost_price&.to_f
      end

      def accounts = @accounts ||= company.ml_accounts.order(:created_at).to_a

      # Canais de venda da conta (só os conectados aparecem na escolha). Outro canal entra aqui.
      def channels
        [ { key: "mercado_livre", name: "Mercado Livre", connected: accounts.any?,
            accounts: accounts.map { |a| { id: a.id, nickname: a.nickname, status: a.status, can_write: Context.write_scope?(a) } } } ]
      end

      # A autorização do ML precisa do escopo de escrita para criar anúncios e promoções.
      def self.write_scope?(account)
        scope = account.scope.to_s.split(/[\s,]+/)
        scope.empty? || scope.include?("write")
      end
    end
  end
end
