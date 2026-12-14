# "Anunciar / Publicar" (30/11/2026): categoria do Mercado Livre (só leitura no ML): sugestões pelo preditor e os
# campos da categoria (obrigatórios, os que aceitam variação, limite do título), guardados no rascunho.
module Catalog
  module Publishing
    module Category
      MAX_VALUES = 150

      module_function

      def suggest(client, query)
        list = Array(client.domain_discovery(query.to_s.squish.first(120))).filter_map do |r|
          next if r["category_id"].blank?

          { id: r["category_id"], name: r["category_name"], domain_id: r["domain_id"], domain_name: r["domain_name"] }
        end.uniq { |r| r[:id] }
        # caminho completo, da categoria principal até a última subcategoria (14/12/2026, pedido do dono)
        list.map { |c| c.merge(path: path_of(client, c[:id])) }
      end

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
