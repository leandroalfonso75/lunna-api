# Onde fica cada parte no recorte do produto (chamadas e lupas das artes v3): visão com coordenadas.
# => { "parte" => [x0, y0, x1, y1] (0 a 1000, sobre o recorte) }. Sem resposta, as chamadas apontam para as laterais.
module Catalog
  module Images
    module Locator
      module_function

      def call(router, model, jpg, parts)
        parts = parts.compact_blank.uniq.first(8)
        return [ {}, nil ] if parts.empty?

        q = "A imagem mostra um produto. Para cada parte abaixo, devolva a caixa onde ela aparece, [x0, y0, x1, y1] de 0 a " \
            "1000 (x da esquerda, y de cima), justa na parte; null se não estiver visível. Responda só JSON: " \
            "{\"caixas\": {\"parte\": [x0, y0, x1, y1] ou null}}.\n" + parts.map { |pt| "- #{pt}" }.join("\n")
        data, cost = router.json(model, q, [ "data:image/jpeg;base64,#{Base64.strict_encode64(jpg)}" ], max_tokens: 800)
        boxes = data["caixas"].is_a?(Hash) ? data["caixas"] : {}
        [ boxes.select { |k, b| parts.include?(k) && b.is_a?(Array) && b.size == 4 && b.all? { |v| v.is_a?(Numeric) && v.between?(0, 1000) } && b[2] > b[0] && b[3] > b[1] }, cost ]
      rescue OpenRouter::Error
        [ {}, nil ]
      end
    end
  end
end
