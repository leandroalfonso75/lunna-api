require "net/http"

# Fotos reais dos componentes de um kit (29/11/2026), para montar a capa, as artes e as cenas do kit. Ordem de busca:
#   1. ficha do produto vinda do ERP com aquele SKU (ou a variação com aquele SKU: foto da variação, senão a do produto);
#   2. o anúncio mais vendido com aquele SKU no marketplace (fotos lidas pela API, só leitura).
# Tamanho relativo de cada componente: a maior medida da embalagem na ficha (proporções plausíveis); sem medida,
# a montagem usa o mesmo tamanho para todos.
module Catalog
  module Images
    class KitSource
      Part = Struct.new(:sku, :name, :qty, :scale, :photo, :mime, keyword_init: true)

      def initialize(company, ml_client: nil, downloader: nil)
        @company = company
        @ml_client = ml_client
        @downloader = downloader || method(:download)
      end

      # comps: [ { "sku", "quantity" } ] => [ Part ] (componentes sem foto ficam de fora; ver #missing)
      def parts(comps)
        @missing = []
        comps.filter_map do |c|
          sku = c["sku"].to_s
          next if sku.blank?

          photo, mime, scale = from_catalog(sku) || from_marketplace(sku)
          next (@missing << sku) && nil unless photo

          Part.new(sku: sku, name: name_of(sku), qty: [ c["quantity"].to_f.round, 1 ].max, scale: scale, photo: photo, mime: mime)
        end
      end

      def missing = @missing || []

      private

      def name_of(sku) = @company.olist_products.where(sku: sku).where.not(status: "E").pick(:description) || sku

      def from_catalog(sku)
        erp = @company.catalog_products.where(source: "erp")
        product = erp.find_by(sku: sku)
        key = nil
        unless product
          product = erp.where("variations @> ?", [ { sku: sku } ].to_json).first
          key = product&.variations&.find { |v| v["sku"] == sku }&.dig("key")
        end
        return nil unless product

        fotos = product.assets.where(kind: "foto").order(:position, :id)
        photo = (key && fotos.find_by(variation_key: key)) || fotos.find_by(variation_key: nil) || fotos.first
        return nil unless photo

        dims = [ product.package_width, product.package_height, product.package_length ].compact.map(&:to_f)
        [ photo.data, photo.mime, dims.max ]
      end

      def from_marketplace(sku)
        item = MlItem.where(ml_account_id: @company.ml_accounts.select(:id), sku: sku).order(sold_quantity: :desc).first
        return nil unless item

        url = begin
          ml_client&.item_pictures(item.item_id)&.filter_map { |p| p["secure_url"] || p["url"] }&.first
        rescue StandardError
          nil
        end
        bytes, mime = @downloader.call(url || item.thumbnail.to_s.sub(/-I\.jpg\z/, "-O.jpg"))
        bytes ? [ bytes, mime, nil ] : nil
      end

      def ml_client
        return @ml_client if @ml_client

        account = @company.ml_accounts.order(:created_at).find { |a| a.access_token.present? }
        return nil unless account

        Ml::OAuth.refresh!(account)
        @ml_client = Ml::Client.new(access_token: account.access_token)
      rescue StandardError
        nil
      end

      def download(url, limit = 3)
        uri = URI.parse(url.to_s)
        return nil unless uri.is_a?(URI::HTTPS) && limit.positive?

        res = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 15, read_timeout: 20) { |h| h.request(Net::HTTP::Get.new(uri)) }
        return download(res["location"], limit - 1) if res.is_a?(Net::HTTPRedirection) && res["location"]
        return nil unless res.is_a?(Net::HTTPSuccess) && res.body.bytesize <= 15.megabytes

        mime = res.content_type.to_s.downcase
        %w[image/jpeg image/png image/webp].include?(mime) ? [ res.body, mime ] : nil
      rescue StandardError
        nil
      end
    end
  end
end
