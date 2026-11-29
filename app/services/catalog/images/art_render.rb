# Desenha uma arte com texto a partir do recorte real, do cenário e dos componentes (kit) — usado na geração e quando o
# usuário edita o texto (redesenha sem IA, sem custo). => [jpg, cor de destaque, problemas da conferência da arte]
module Catalog
  module Images
    module ArtRender
      module_function

      def call(rec_png, arte, kind, accent:, background:, parts:, tools: Tools)
        items = Array(arte["itens"])
        spec = { kind: kind, title: arte["titulo"].to_s, support: arte["apoio"].to_s, accent: accent,
                 items: items.map { |i| { text: i["texto"], detail: i["detalhe"], icon: i["icone"], key: i["chave"] } },
                 measures: items.each_with_object({}) { |i, h| h[i["chave"]] = i["detalhe"] if %w[altura largura].include?(i["chave"]) },
                 points: arte["pontos"] }
        tools.art(rec_png, spec, background: background,
                                 parts: parts.each_with_index.map { |a, i| { png: a.data, label: items[i]&.dig("texto").presence || a.name.to_s.sub(/\Acomponente: /, ""), qty: a.check.to_h["qtd"] || 1 } })
      end

      # usuário editou o texto: mantém ícones, pontos e componentes; redesenha
      def edit!(asset, title:, support:, items:)
        product = asset.catalog_product
        rec = product.assets.find_by(id: asset.source_asset_id, kind: "recorte") or raise Tools::Error, "o recorte desta arte não existe mais; gere a arte de novo"

        arte = asset.check.to_h["arte"].to_h.deep_dup
        old = Array(arte["itens"])
        arte["itens"] = items.each_with_index.filter_map do |it, i|
          next if it[:text].blank?

          (old[i] || { "icone" => "check" }).merge("texto" => it[:text], "detalhe" => it[:detail].to_s)
        end
        arte.merge!("titulo" => title, "apoio" => support, "editado" => true)
        parts = product.assets.where(id: Array(arte["partes"]), kind: "recorte").sort_by { |a| Array(arte["partes"]).index(a.id) }
        jpg, _color, problems = call(rec.data, arte, arte["tipo"] || asset.scene.to_s.delete_prefix("arte_"), accent: product.images_job["accent"],
                                     background: product.assets.find_by(kind: "fundo")&.data, parts: parts)
        motivo = problems.any? ? "conferência da arte: #{problems.join('; ')}" : "texto editado por você"
        asset.update!(data: jpg, mime: "image/jpeg", review_status: "pendente",
                      check: asset.check.merge("arte" => arte, "aprovada" => problems.empty?, "motivo" => motivo, "problemas" => problems))
      end
    end
  end
end
