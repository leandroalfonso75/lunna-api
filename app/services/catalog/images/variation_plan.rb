# Imagens próprias por variação (18/12/2026, pedido do dono). A galeria tem até 10 posições: as "próprias" são geradas
# uma vez para CADA variação (a partir da foto real dela) e as "em comum" uma única vez, reaproveitadas em todas.
# Ex.: 3 próprias × 5 variações + 7 em comum = 22 imagens.
#
# Guardado em catalog_products.images_plan:
#   "enabled" a caixa "Criar imagens diferentes por variação" está marcada (padrão: imagens iguais em todas)
#   "slots"   [{ "scene" => "capa_ia", "own" => true }, ...]  (tipo repetido vira "modelo~2", "modelo~3"...)
#   "targets" [chaves das variações que recebem imagens próprias] (nil = todas)
#   "notes"   { chave => "orientação da variação" }
# Na publicação cada variação usa primeiro as fotos dela e depois as em comum (Publishing::Context#candidates_for); por
# isso as próprias vêm sempre antes.
# pending: só o que falta gerar; assim "gerar o restante" (depois da amostra, do limite diário ou de uma queda) não
# repete nem cobra de novo o que já está pronto.
module Catalog
  module Images
    class VariationPlan
      ART = "arte".freeze # arte com texto: projetada uma vez pelo diretor de arte, por isso sempre em comum
      NOTE_MAX = 300

      Item = Struct.new(:key, :scene, :position, keyword_init: true)

      def self.normalize(raw, product)
        raw = raw.to_h.deep_stringify_keys
        keys = product.variations.map { |v| v["key"] }
        slots = Array(raw["slots"]).filter_map do |s|
          s = s.to_h.stringify_keys
          scene = Gallery.base(s["scene"])
          next unless scene == ART || Gallery::SCENES.key?(scene)

          { "scene" => scene, "own" => scene != ART && ActiveModel::Type::Boolean.new.cast(s["own"]) == true }
        end.first(Gallery::MAX_GALLERY)
        slots = slots.sort_by.with_index { |s, i| [ s["own"] ? 0 : (s["scene"] == ART ? 2 : 1), i ] } # próprias, em comum, artes
        seen = Hash.new(0)
        slots.each { |s| (n = (seen[s["scene"]] += 1)) > 1 && s["scene"] != ART && s["scene"] = "#{s['scene']}~#{n}" }
        notes = raw["notes"].to_h.slice(*keys).transform_values { |t| t.to_s.squish.first(NOTE_MAX) }.compact_blank
        { "enabled" => ActiveModel::Type::Boolean.new.cast(raw["enabled"]) == true, "slots" => slots, "targets" => (raw["targets"].nil? ? nil : Array(raw["targets"]).map(&:to_s) & keys), "notes" => notes }.compact
      end

      attr_reader :product

      def initialize(product, plan = nil)
        @product = product
        @plan = self.class.normalize(plan || product.images_plan, product)
      end

      def slots = @plan["slots"]
      def own = slots.select { |s| s["own"] }
      def common = slots.reject { |s| s["own"] }
      def note(key) = @plan["notes"][key]
      def targets = @plan["targets"] || product.variations.map { |v| v["key"] }
      def label(key) = product.variations.find { |v| v["key"] == key }.to_h.then { |v| v["attrs"].to_h.values.join(" / ").presence || v["sku"].presence || "Variação" }

      # variações escolhidas sem foto real: não dá para gerar (a cor do produto vem da foto)
      def without_photo = @without_photo ||= targets.reject { |k| photo?(k) }
      def ready = targets - without_photo

      # posições que faltam, na ordem: em comum, depois cada variação inteira. sample: só as próprias desta variação.
      def pending(sample: nil)
        own_keys = sample ? ready & [ sample ] : ready
        commons = sample ? [] : common.reject { |s| s["scene"] == ART }.each_with_index.filter_map { |s, i| item(nil, s, i) }
        commons + own_keys.flat_map { |k| own.each_with_index.filter_map { |s, i| item(k, s, i) } }
      end

      def arts_wanted = common.count { |s| s["scene"] == ART }
      def arts_pending = [ arts_wanted - existing.count { |k, scene| k.nil? && scene.to_s.start_with?("arte_") }, 0 ].max
      def arts_position = common.index { |s| s["scene"] == ART }.to_i + 1

      def pending_count(sample: nil) = pending(sample: sample).size + (sample ? 0 : arts_pending)
      def total = own.size * ready.size + common.size

      private

      def item(key, slot, index)
        Item.new(key: key, scene: slot["scene"], position: index + 1) unless existing.include?([ key, slot["scene"] ])
      end

      # o que já está na galeria (excluída conta como faltando)
      def existing
        @existing ||= product.assets.where(kind: "foto").where.not(scene: nil)
                             .where("review_status IS DISTINCT FROM 'reprovada'").reorder(nil).pluck(:variation_key, :scene)
      end

      def photo?(key)
        @with_photo ||= product.assets.where(kind: "referencia").where.not(variation_key: nil).reorder(nil).distinct.pluck(:variation_key)
        return true if @with_photo.include?(key)
        return false unless product.kind == "kit" && !product.no_reference_skus && product.kit_with_variations

        v = product.variations.find { |x| x["key"] == key }
        v.present? && product.components_for(v.merge("kit" => true)).any?
      end
    end
  end
end
