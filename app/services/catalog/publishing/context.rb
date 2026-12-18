# "Anunciar / Publicar" (30/11/2026): o que a publicação precisa saber do produto, lido uma vez — variações (slots),
# fotos de cada variação na ordem da galeria (capa primeiro), estoque e custo vindos do Lunna (kit: o componente que
# acaba primeiro, dividido pela quantidade usada) e as contas do canal.
module Catalog
  module Publishing
    class Context
      MAX_PICTURES = 10 # por anúncio/variação, quando a categoria não diz (o ML aceita 10 por variação e 12 por anúncio)
      CLEAN_COVER = %w[recorte].freeze # origem das fotos de fundo limpo (recorte da foto real em fundo branco)

      attr_reader :product, :company, :pub

      # pub: a publicação (ordem das fotos e as tiradas desta publicação ficam no rascunho)
      def initialize(product, pub = nil)
        @product = product
        @company = product.company
        @pub = pub
      end

      # SKU próprio desta publicação (14/12/2026, "Dados desta conta" ao replicar para outra conta): data["skus"][slot]
      def slots
        @slots ||= begin
          over = pub&.data.to_h["skus"].to_h
          CatalogPublication.slots(product).map { |s| over[s[:key]].present? ? s.merge(sku: over[s[:key]].to_s) : s }
        end
      end
      def variations? = slots.first[:key] != CatalogPublication::SIMPLE_SLOT

      def max_pictures
        cat = pub&.data.to_h["category"].to_h
        (variations? ? cat["max_pictures_per_item_var"] : cat["max_pictures_per_item"]).presence&.to_i || MAX_PICTURES
      end

      # todas as fotos do produto, na ordem da galeria (inclusive as que ainda aguardam aprovação)
      def photos
        @photos ||= product.assets.select { |a| a.kind == "foto" }.sort_by { |a| [ a.position.to_i, a.id ] }
      end

      # fotos que podem ir para uma variação: as dela e as gerais do produto
      def candidates_for(slot_key)
        own = slot_key == CatalogPublication::SIMPLE_SLOT ? [] : photos.select { |a| a.variation_key == slot_key }
        own + photos.select { |a| a.variation_key.nil? }
      end

      # fotos escolhidas para a variação, na ordem da publicação (a primeira é a capa). Sem escolha salva: as aprovadas (ou
      # enviadas pelo usuário / vindas do ERP), as da variação primeiro. As que o usuário tirou não entram; foto nova
      # (gerada depois) entra no fim, se aprovada.
      def kept_for(slot_key)
        cands = candidates_for(slot_key)
        cfg = pub&.data.to_h.dig("photos", slot_key).to_h
        order = Array(cfg["order"]).map(&:to_i)
        off = Array(cfg["off"]).map(&:to_i)
        by_id = cands.index_by(&:id)
        chosen = order.filter_map { |id| by_id[id] unless off.include?(id) }
        rest = cands.reject { |a| order.include?(a.id) || off.include?(a.id) || !approved?(a) }
        chosen + rest
      end

      def photos_for(slot_key) = kept_for(slot_key).first(max_pictures)
      def approved?(asset) = asset.review_status.nil? || asset.review_status == "aprovada"
      def clean_cover?(asset) = CLEAN_COVER.include?(asset.origin.to_s) || asset.scene.to_s == "capa" || Catalog::Images::Gallery::WHITE_SCENES.include?(Catalog::Images::Gallery.base(asset.scene))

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
      # Razão de estoque do Lunna para a conta do anúncio (14/12/2026; Stock::Ledger): id da conta, nil (controle único
      # do produto) ou :erp. Produto do ERP: sempre :erp.
      def lunna_ledger
        return @lunna_ledger if defined?(@lunna_ledger)

        @lunna_ledger = product.from_erp? ? :erp : Stock::Ledger.for(product, pub&.ml_account)
      end

      # variação sem estoque que vai com 1 unidade (e é zerada no ML logo depois de publicar), se o usuário marcou
      def one_then_zero? = pub&.data.to_h["stock_one_then_zero"] == true
      # estoque a publicar informado na conferência (16/12/2026): vale só para este anúncio e não é zerado depois
      def typed_stock(slot_key) = pub&.data.to_h.dig("publish_stock", slot_key).to_i
      def placeholder_stock?(slot_key) = one_then_zero? && !typed_stock(slot_key).positive? && !stock_for(slot_key).to_f.positive?

      def publish_quantity(slot_key)
        return typed_stock(slot_key) if typed_stock(slot_key).positive?
        return 1 if placeholder_stock?(slot_key)

        stock_for(slot_key).to_f.floor.clamp(0, 99_999)
      end

      def stock_for(slot_key)
        if lunna_ledger != :erp
          key = slot_key == CatalogPublication::SIMPLE_SLOT ? nil : slot_key
          moves = Stock::Ledger.movements(product, key, lunna_ledger)
          return Stock::Fifo.call(moves.to_a).balance if moves.exists?

          v = key && (product.variations.find { |x| x["key"] == key } || {})
          return (v ? v["stock"] : product.initial_stock)&.to_f
        end
        if slot_key == CatalogPublication::SIMPLE_SLOT
          erp = stock_source_for(slot_key) == "erp" ? stock_info[:stock] : nil
          erp.nil? ? product.initial_stock&.to_f : erp
        else
          v = product.variations.find { |x| x["key"] == slot_key } || {}
          erp = stock_source_for(slot_key) == "erp" ? stock_info.dig(:variations, slot_key, :stock) : nil
          erp.nil? ? v["stock"]&.to_f : erp
        end
      end

      # De onde vem o estoque do anúncio (14/12/2026): "erp" (o Olist manda; lançar lá) ou "lunna" (estoque inicial do
      # produto, que pode ser informado na própria tela do Anunciar). Kit do Lunna com componente fora do ERP: "lunna".
      def stock_source_for(slot_key)
        return "lunna" if lunna_ledger != :erp && !product.from_erp?
        return "erp" if product.stock_unified # controle único pelo ERP

        if slot_key == CatalogPublication::SIMPLE_SLOT
          return "erp" if product.from_erp? || in_erp?(product.sku)
          return "erp" if product.kind == "kit" && product.kit_components.any? && product.kit_components.all? { |c| in_erp?(c["sku"]) }

          "lunna"
        else
          v = product.variations.find { |x| x["key"] == slot_key } || {}
          return "erp" if in_erp?(v["sku"])
          return "erp" if v["kit"] && Array(v["components"]).any? && Array(v["components"]).all? { |c| in_erp?(c["sku"]) }

          "lunna"
        end
      end

      def in_erp?(sku)
        @erp_skus ||= company.olist_products.where(sku: (slots.map { |s| s[:sku] } + [ product.sku ] + product.component_skus).compact, status: "A").pluck(:sku).to_set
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
