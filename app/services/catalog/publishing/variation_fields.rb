# Campo do Mercado Livre de cada eixo de variação (22/12/2026). O ML só monta a escolha de variações (o seletor de tons,
# cores...) pelos campos que a categoria marca para variação. A regra fixa "Tom → Cor" pôs o tom das bases da
# MANUORTIZ em COLOR, que em Bases faciais não é campo de variação, e os 100 anúncios ficaram sem seletor.
module Catalog
  module Publishing
    module VariationFields
      # campos que a categoria marca para variação, mas que não são eixos (identificação do produto)
      NOT_AXES = %w[GTIN SELLER_SKU EMPTY_GTIN_REASON AGID MPN PACKAGE_HEIGHT PACKAGE_WIDTH PACKAGE_LENGTH PACKAGE_WEIGHT PACKAGE_DATA_SOURCE].freeze

      # nome do campo quando a categoria não o lista (para o aviso nunca mostrar o código)
      KNOWN_NAMES = { "COLOR" => "Cor", "MAIN_COLOR" => "Cor principal", "SIZE" => "Tamanho", "VOLTAGE" => "Voltagem", "FLAVOR" => "Sabor",
                      "FRAGRANCE" => "Fragrância", "MODEL" => "Modelo" }.freeze

      module_function

      def options(category) = Array(category.to_h["attributes"]).select { |a| a["variation"] && !NOT_AXES.include?(a["id"]) }

      # o campo do eixo: o atual se serve; senão o da categoria com o mesmo nome; senão o único de variação; senão o
      # palpite (Cor → COLOR...) se for de variação; senão o atual (a conferência avisa)
      def pick(category, axis, current)
        opts = options(category)
        ids = Array(category.to_h["attributes"]).map { |a| a["id"] }
        by_name = ->(list) { list.find { |a| MlPayload.norm(a["name"]) == MlPayload.norm(axis) }&.dig("id") }
        if opts.empty?
          return ids.include?(current) ? current : (by_name.(Array(category.to_h["attributes"])) || current)
        end
        return current if opts.any? { |a| a["id"] == current }

        guess = Prefill::AXIS_GUESS.find { |re, _| axis.to_s.strip.match?(re) }&.last
        by_name.(opts) || (opts.one? ? opts.first["id"] : nil) || (opts.find { |a| a["id"] == guess }&.dig("id")) || current
      end

      def fit(data, axes)
        cat = data["category"]
        return data if cat.blank?

        data.merge("variation_attributes" => Array(axes).to_h { |axis| [ axis, pick(cat, axis, data.dig("variation_attributes", axis)) ] }.compact)
      end

      # texto da conferência quando o campo escolhido não monta a escolha de variações; nil quando está certo
      def problem(category, axis, current)
        opts = options(category)
        return nil if opts.empty? || current.blank? || opts.any? { |a| a["id"] == current }

        chosen = Array(category.to_h["attributes"]).find { |a| a["id"] == current }&.dig("name") || KNOWN_NAMES[current] || current.to_s.tr("_", " ").capitalize
        "O campo \"#{chosen}\" não monta a escolha de variações nesta categoria: para a variação \"#{axis}\", use #{opts.map { |a| "\"#{a['name']}\"" }.join(' ou ')}."
      end
    end
  end
end
