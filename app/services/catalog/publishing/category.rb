# "Anunciar / Publicar" (30/11/2026): categoria do Mercado Livre (só leitura no ML): sugestões pelo preditor e os
# campos da categoria (obrigatórios, os que aceitam variação, limite do título), guardados no rascunho.
module Catalog
  module Publishing
    module Category
      MAX_VALUES = 150

      module_function

      # Sugestões (18/12/2026): 1) a do cadastro do produto, quando o caminho existe no Mercado Livre; 2) uma irmã da
      # sugerida cujo nome é o do produto (ex.: "Primer Facial" para um primer, quando o preditor devolve "Outros"); 3) as do
      # preditor do ML, pelo texto e pelo nome do produto; 4) as outras irmãs de "Outros", para o usuário comparar.
      # "Outros" não é rebaixada sem motivo: em alguns produtos (ex.: pó facial) é a que o próprio ML usa.
      def suggest(client, query, product: nil)
        list = []
        if product && (id = resolve_path(client, product.category))
          list << { id: id, name: nil, domain_id: nil, domain_name: nil, source: "produto" }
        end
        found = [ query, product&.name ].map { |q| q.to_s.squish.first(120) }.compact_blank.uniq.flat_map { |q| Array(client.domain_discovery(q)) }
        predicted = found.filter_map do |r|
          next if r["category_id"].blank?

          { id: r["category_id"], name: r["category_name"], domain_id: r["domain_id"], domain_name: r["domain_name"], source: "mercado_livre" }
        end.uniq { |r| r[:id] }
        siblings = siblings_of_other(client, predicted.first)
        text = words("#{query} #{product&.name}")
        same, rest = siblings.partition { |c| text.include?(words(c[:name]).first) }
        list = (list + same + predicted + rest).uniq { |r| r[:id] }.first(10)
        # caminho completo, da categoria principal até a última subcategoria (14/12/2026, pedido do dono)
        list.map { |c| c.merge(path: path_of(client, c[:id])) }.map { |c| c.merge(name: c[:name] || c[:path].to_s.split(" › ").last) }
      end

      # "Beleza > Maquiagem > Rosto > Primer Facial" → id da categoria, só se cada nível existir no ML e o último for final.
      def resolve_path(client, text)
        names = text.to_s.split(/\s*[>›]\s*/).map { |n| norm(n) }.compact_blank
        return nil if names.size < 2

        node = Array(client.root_categories).find { |c| norm(c["name"]) == names.first } or return nil
        names.drop(1).each do |name|
          node = Array(client.category(node["id"])["children_categories"]).find { |c| norm(c["name"]) == name } or return nil
        end
        Array(client.category(node["id"])["children_categories"]).empty? ? node["id"] : nil
      rescue Ml::Client::Error
        nil
      end

      def siblings_of_other(client, top)
        return [] unless top && norm(top[:name]).match?(/\Aoutr[oa]s\b/)

        parent = Array(client.category(top[:id])["path_from_root"])[-2] or return []
        Array(client.category(parent["id"])["children_categories"]).reject { |c| c["id"] == top[:id] }
          .map { |c| { id: c["id"], name: c["name"], domain_id: nil, domain_name: parent["name"], source: "vizinha" } }
      rescue Ml::Client::Error
        []
      end

      def norm(text) = I18n.transliterate(text.to_s).downcase.squish
      def words(text) = norm(text).gsub(/[^a-z0-9 ]/, " ").split.map { |w| w.delete_suffix("s") }

      def path_of(client, category_id)
        Array(client.category(category_id)["path_from_root"]).map { |p| p["name"] }.join(" › ").presence
      rescue StandardError
        nil
      end

      def load(client, category_id)
        cat = client.category(category_id)
        settings = cat["settings"].to_h
        attrs = Array(client.category_attributes(category_id)).filter_map do |a|
          tags = a["tags"].to_h
          next if tags["read_only"]

          { "id" => a["id"], "name" => a["name"], "value_type" => a["value_type"],
            "required" => tags["required"] == true || tags["catalog_required"] == true,
            "variation" => tags["allow_variations"] == true || tags["variation_attribute"] == true,
            "hidden" => tags["hidden"] == true, "unit" => a["default_unit"], "multivalued" => tags["multivalued"] == true,
            "relevance" => a["relevance"], "units" => Array(a["allowed_units"]).map { |u| u["id"] },
            "hint" => a["hint"].presence || a["tooltip"].presence,
            "values" => Array(a["values"]).first(MAX_VALUES).map { |v| { "id" => v["id"], "name" => v["name"] } } }
        end
        { "id" => cat["id"], "name" => cat["name"], "path" => Array(cat["path_from_root"]).map { |p| p["name"] }.join(" › "),
          "domain_id" => settings["catalog_domain"], "max_title_length" => settings["max_title_length"],
          "listing_allowed" => settings["listing_allowed"] != false, "max_pictures_per_item" => settings["max_pictures_per_item"],
          "max_pictures_per_item_var" => settings["max_pictures_per_item_var"], "attributes" => attrs }
      end
    end
  end
end
