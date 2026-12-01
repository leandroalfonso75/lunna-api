# "Anunciar / Publicar" › Fotos › "Aplicar esta ordem em todas as variações" (30/11/2026, pedido do dono).
#
# As fotos das variações são equivalentes: muda só a cor ou o tom (a modelo de blusa azul na posição 2 da variação azul →
# a mesma cena com a blusa amarela na posição 2 da amarela). Quem casa as fotos é a IA com visão (chave da plataforma,
# registrada como chamada paga com o custo real): vê as fotos da variação de referência na ordem e as de cada outra
# variação e diz qual é a equivalente de cada posição. O que o Lunna já sabe ajuda antes da IA: foto geral do produto (a
# mesma em todas as variações) casa pelo próprio arquivo. O código confere a resposta (cada foto uma vez só, nenhum id
# inventado); se a IA falhar, casa pelo papel na galeria (capa, cena, página da arte) e, sem papel, pela posição.
# Fotos sem equivalente vão para o fim, na ordem em que estavam, e são contadas para a tela avisar.
module Catalog
  module Publishing
    class PhotoMatch
      THUMB = 384
      MAX_SIDE = 12

      PROMPT = <<~TXT.freeze
        Você organiza fotos de um anúncio com variações (cores ou tons do mesmo produto). As primeiras imagens (R1, R2, ...)
        são as fotos da variação de referência, NA ORDEM de publicação. As seguintes (A1, A2, ...) são fotos de outra variação.
        Para cada foto R, diga qual foto A é a equivalente: a mesma cena, pose, enquadramento ou página de arte, mudando só a
        cor ou o tom do produto. Se nenhuma for equivalente, use null. Cada foto A pode ser usada uma vez só.
        A ordem das imagens enviadas é: %<labels>s.
        Responda só JSON: {"pares":[{"r":"R1","a":"A3"},{"r":"R2","a":null}]}
      TXT

      Result = Struct.new(:photos, :report, :cost, keyword_init: true)

      def self.call(pub, source:, order:, off:, user:, router: nil, tools: Catalog::Images::Tools) = new(pub, source, order, off, user, router, tools).call

      def initialize(pub, source, order, off, user, router, tools)
        @pub = pub
        @ctx = Context.new(pub.catalog_product, pub)
        @source = source.to_s
        @order = Array(order).map(&:to_i)
        @off = Array(off).map(&:to_i)
        @user = user
        @router = router
        @tools = tools
        @cost = 0.0
      end

      def call
        by_id = @ctx.photos.index_by(&:id)
        src = @order.filter_map { |id| by_id[id] }
        src_off = @off.filter_map { |id| by_id[id] }
        photos = (@pub.data["photos"] || {}).deep_dup
        photos[@source] = { "order" => src.map(&:id), "off" => src_off.map(&:id) }
        report = []
        @ctx.slots.each do |slot|
          next if slot[:key] == @source

          cands = @ctx.candidates_for(slot[:key])
          current = @ctx.kept_for(slot[:key])
          mapping, method, note = match(src + src_off, cands)
          shared = mapping.count { |id, p| p.id == id }
          new_order = src.filter_map { |p| mapping[p.id] }
          new_off = src_off.filter_map { |p| mapping[p.id] }
          used = new_order + new_off
          rest = (current + (cands - current)).reject { |p| used.include?(p) }
          unmatched_kept = rest.select { |p| current.include?(p) }
          photos[slot[:key]] = { "order" => (new_order + unmatched_kept).map(&:id).uniq, "off" => (new_off + (rest - unmatched_kept)).map(&:id).uniq }
          report << { slot: slot[:key], name: slot[:name], matched: new_order.size + new_off.size - shared, shared: shared, unmatched: unmatched_kept.size, method: method, note: note }
        end
        Result.new(photos: photos, report: report, cost: @cost.round(6))
      end

      private

      # => [ { id_referência => foto_equivalente }, método, observação ]
      def match(src, cands)
        mapping = {}
        shared = src.select { |p| p.variation_key.nil? && cands.include?(p) }
        shared.each { |p| mapping[p.id] = p } # a mesma foto geral vale para todas as variações
        rest_src = src - shared
        rest_cands = cands.reject { |p| p.variation_key.nil? }
        return [ mapping, "arquivo", nil ] if rest_src.empty? || rest_cands.empty?

        begin
          ai = ai_match(rest_src.first(MAX_SIDE), rest_cands.first(MAX_SIDE))
          [ mapping.merge(ai), "ia", nil ]
        rescue StandardError => e
          Rails.logger.warn("[publicar] casamento de fotos pela IA falhou: #{e.class}: #{e.message}")
          [ mapping.merge(role_match(rest_src, rest_cands)), "papel", "A IA não respondeu; casei pelo papel na galeria e, sem papel, pela posição." ]
        end
      end

      def ai_match(src, cands)
        cfg = Catalog::Images::Config.new(@pub.company)
        router = @router || Catalog::Images::OpenRouter.new(cfg.key)
        labels = src.each_index.map { |i| "R#{i + 1}" } + cands.each_index.map { |i| "A#{i + 1}" }
        urls = (src + cands).map { |a| "data:image/jpeg;base64,#{Base64.strict_encode64(small(a))}" }
        data, cost = router.json(cfg.check_model, format(PROMPT, labels: labels.join(", ")), urls, max_tokens: 1200)
        @cost += cost.to_f
        CatalogImageGeneration.create!(company: @pub.company, user: @user, catalog_product: @pub.catalog_product, purpose: "ordem_fotos",
                                       model: cfg.check_model, key_source: cfg.key_source, status: data.present? ? "conferida" : "falhou", cost_usd: cost)
        raise ArgumentError, "resposta sem pares" unless data["pares"].is_a?(Array)

        used = {}
        data["pares"].each_with_object({}) do |pair, h|
          r = pair.to_h["r"].to_s[/\AR(\d+)\z/, 1]&.to_i
          a = pair.to_h["a"].to_s[/\AA(\d+)\z/, 1]&.to_i
          next unless r && a && r.between?(1, src.size) && a.between?(1, cands.size) # nada inventado
          next if used[a] || h.key?(src[r - 1].id) # cada foto uma vez só

          used[a] = true
          h[src[r - 1].id] = cands[a - 1]
        end
      end

      # papel na galeria (capa, cena, página da arte; a 2ª do mesmo papel com a 2ª) e, sem papel, a posição
      def role_match(src, cands)
        key = ->(list, a) { [ a.scene.presence || "posicao", list.select { |x| x.scene == a.scene }.index(a) ] }
        by_key = cands.index_by { |a| key.(cands, a) }
        used = []
        out = {}
        src.each_with_index do |a, i|
          m = a.scene.present? ? by_key[key.(src, a)] : nil
          m ||= cands[i] if a.scene.blank? && cands[i]&.scene.blank?
          next if m.nil? || used.include?(m)

          used << m
          out[a.id] = m
        end
        out
      end

      def small(asset)
        @tools.thumb(asset.data, THUMB)
      rescue StandardError
        asset.data
      end
    end
  end
end
