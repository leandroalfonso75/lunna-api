# Desenha uma arte com texto a partir do recorte real, do cenário e dos componentes (kit) — usado na geração e quando o
# usuário edita o texto (redesenha sem IA, sem custo). => [jpg, cor de destaque, problemas da conferência da arte]
module Catalog
  module Images
    module ArtRender
      module_function

      # estilos visuais das artes v3 (bin/catalog_art3.py): a galeria alterna entre eles, mantendo fonte e paleta.
      # O "classico" (cartões com ícone, o de antes) saiu do rodízio a pedido do dono (14/12/2026); fica só para as
      # artes antigas, que continuam se redesenhando iguais ao editar o texto.
      STYLES = %w[faixa editorial minimal].freeze

      def call(rec_png, arte, kind, accent:, background:, parts:, tools: Tools)
        items = Array(arte["itens"])
        spec = { kind: kind, title: arte["titulo"].to_s, support: arte["apoio"].to_s, accent: accent,
                 items: items.map { |i| { text: i["texto"], detail: i["detalhe"], icon: i["icone"], key: i["chave"] } },
                 measures: items.each_with_object({}) { |i, h| h[i["chave"]] = i["detalhe"] if %w[altura largura].include?(i["chave"]) },
                 points: arte["pontos"] }
        tools.art(rec_png, spec, background: background,
                                 parts: parts.each_with_index.map { |a, i| { png: a.data, label: items[i]&.dig("texto").presence || a.name.to_s.sub(/\Acomponente: /, ""), qty: a.check.to_h["qtd"] || 1 } })
      end

      # Artes v3: onde ficam os textos editáveis de cada molde (item = [campo do texto, campo do detalhe])
      V3_LISTS = { "hero" => [ "tags", nil, nil ], "person" => [ "tags", nil, nil ], "cards" => %w[items title text], "callouts" => %w[callouts title text],
                   "zoom" => %w[zooms title text], "numbers" => %w[numbers value label], "measures" => %w[numbers value label],
                   "whats_in" => %w[items title text], "compare" => [ "compare", nil, nil ] }.freeze

      # visão plana para a tela editar: título, apoio e itens (texto + detalhe)
      def v3_editable(page)
        list, a, b = V3_LISTS.fetch(page["template"], [ "items", "title", "text" ])
        itens = Array(page[list]).map do |el|
          if list == "tags" then { "texto" => el.to_s, "detalhe" => "" }
          elsif list == "compare" then { "texto" => Array(el["items"]).join(" · "), "detalhe" => el["variation_key"].to_s }
          else { "texto" => el[a].to_s, "detalhe" => el[b].to_s }
          end
        end
        { "titulo" => page["title"].to_s, "apoio" => page["subtitle"].to_s, "itens" => itens }
      end

      def v3_apply(page, title:, support:, items:)
        page = page.deep_dup.merge("title" => title, "subtitle" => support)
        list, a, b = V3_LISTS.fetch(page["template"], [ "items", "title", "text" ])
        current = Array(page[list])
        page[list] = items.each_with_index.filter_map do |it, i|
          next if it[:text].blank?

          if list == "tags" then it[:text]
          elsif list == "compare" then (current[i] || {}).merge("items" => it[:text].split("·").map(&:strip).compact_blank.first(3))
          else (current[i] || {}).merge(a => it[:text], b => it[:detail].to_s)
          end
        end
        page
      end

      # usuário editou o texto: mantém ícones, pontos e componentes; redesenha
      def edit!(asset, title:, support:, items:)
        product = asset.catalog_product
        rec = product.assets.find_by(id: asset.source_asset_id, kind: "recorte") or raise Tools::Error, "o recorte desta arte não existe mais; gere a arte de novo"
        return edit_v3!(asset, rec, title: title, support: support, items: items) if asset.check.dig("arte", "versao") == 3

        arte = asset.check.to_h["arte"].to_h.deep_dup
        old = Array(arte["itens"])
        arte["itens"] = items.each_with_index.filter_map do |it, i|
          next if it[:text].blank?

          (old[i] || { "icone" => "check" }).merge("texto" => it[:text], "detalhe" => it[:detail].to_s)
        end
        arte.merge!("titulo" => title, "apoio" => support, "editado" => true)
        parts = product.assets.where(id: Array(arte["partes"]), kind: "recorte").sort_by { |a| Array(arte["partes"]).index(a.id) }
        jpg, _color, problems = call(rec.data, arte, arte["tipo"] || asset.scene.to_s.delete_prefix("arte_"), accent: product.images_job["accent"],
                                     background: product.assets.find_by(kind: "fundo", name: "cenario-das-artes")&.data, parts: parts)
        motivo = problems.any? ? "conferência da arte: #{problems.join('; ')}" : "texto editado por você"
        asset.update!(data: jpg, mime: "image/jpeg", review_status: "pendente",
                      check: asset.check.merge("arte" => arte, "aprovada" => problems.empty?, "motivo" => motivo, "problemas" => problems))
      end

      def edit_v3!(asset, rec, title:, support:, items:)
        product = asset.catalog_product
        old = asset.check["arte"].except("versao", "titulo", "apoio", "itens")
        page = v3_apply(old, title: title, support: support, items: items)
        spec = page.except("locate").deep_dup
        loc = page["locate"].to_h
        spec["callouts"] = Array(spec["callouts"]).map { |c| (b = loc[c["part"]]) ? c.merge("point" => [ (b[0] + b[2]) / 2, (b[1] + b[3]) / 2 ]) : c }
        spec["zooms"] = Array(spec["zooms"]).filter_map { |z| (b = loc[z["part"]]) ? z.merge("box" => b) : nil }
        spec["compare"] = Array(spec["compare"]).filter_map do |cmp|
          vr = product.assets.find_by(kind: "recorte", variation_key: cmp["variation_key"], name: "recorte-arte-#{cmp['variation_key']}.png") ||
               product.assets.find_by(kind: "recorte", variation_key: cmp["variation_key"], name: "recorte-#{cmp['variation_key']}.png") or next
          v = product.variations.find { |x| x["key"] == cmp["variation_key"] }
          { "png_bytes" => vr.data, "name" => v ? v["attrs"].to_h.map { |k, val| "#{k} #{val}" }.join(" · ") : cmp["variation_key"], "items" => cmp["items"] }
        end
        variation = asset.variation_key && product.variations.find { |v| v["key"] == asset.variation_key }
        spec["badge"] = variation["attrs"].to_h.map { |k, v| "#{k} #{v}" }.join(" · ") if variation
        spec["palette"] = product.images_job["palette3"]
        if page["template"] == "person"
          spec["photo_bytes"] = product.assets.find_by(id: page["photo_asset_id"])&.data
          spec["person_kind"] = page.dig("person", "kind")
          spec["labels"] = page.dig("person", "labels")
          spec["ilustrativa"] = "Imagem ilustrativa"
        end
        jpg, _, problems = Tools.art3(rec.data, spec.compact)
        arte = page.merge("versao" => 3, "editado" => true).merge(v3_editable(page))
        motivo = problems.any? ? "conferência da arte: #{problems.join('; ')}" : "texto editado por você"
        asset.update!(data: jpg, mime: "image/jpeg", review_status: "pendente",
                      check: asset.check.merge("arte" => arte, "aprovada" => problems.empty?, "motivo" => motivo, "problemas" => problems))
      end
    end
  end
end
