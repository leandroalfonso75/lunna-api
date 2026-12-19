# "Anunciar / Publicar" (30/11/2026): as recusas do Mercado Livre em português simples, para a tela.
module Catalog
  module Publishing
    module MlErrors
      # código da validação do ML → texto. %{attr} = atributo citado na mensagem, quando houver.
      CODES = {
        "item.attributes.missing_required" => "Falta preencher um campo obrigatório da categoria: %{attr}.",
        "item.attribute.missing_required" => "Falta preencher um campo obrigatório da categoria: %{attr}.",
        "item.price.invalid" => "O preço não é aceito nesta categoria (abaixo do mínimo ou acima do máximo).",
        "item.category_id.invalid" => "Esta categoria não aceita anúncios; escolha uma categoria mais específica.",
        "item.listing_type_id.requiresPictures" => "O anúncio precisa de fotos.",
        "item.pictures.max" => "Fotos demais para esta categoria.",
        "item.pictures.picture_not_found" => "Uma foto não foi encontrada no Mercado Livre; tente publicar de novo.",
        "item.title.length" => "O título passou do limite de caracteres da categoria.",
        "item.family_name.invalid" => "O título (nome da família) não foi aceito: confira o tamanho e os caracteres.",
        "item.attributes.invalid_length" => "Um campo da ficha técnica passou do tamanho máximo: %{attr}.",
        "item.attribute.invalid.seller.package.dimensions" => "As medidas da embalagem não foram aceitas: use centímetros inteiros e o peso real.",
        "moderations.seller.not_authorized" => "A conta não está autorizada a vender esta marca nesta categoria.",
        "item.gtin.invalid" => "Um EAN não foi aceito pelo Mercado Livre.",
        "item.attribute.missing_conditional_required" => "O Mercado Livre exige nesta categoria: %{attr}.",
        "item.attribute.gtin.invalid" => "Um EAN não foi aceito pelo Mercado Livre.",
        "shipping.me2_adoption_mandatory" => "A conta precisa usar o Mercado Envios.",
        "item.available_quantity.invalid" => "Estoque inválido para publicar (precisa ser maior que zero).",
        "body.invalid_field_types" => "Algum campo foi enviado em formato que o Mercado Livre não aceita.",
        "seller.unable_to_list" => "A conta não pode publicar agora (restrição no Mercado Livre).",
        "item.description.max" => "A descrição passou do tamanho máximo."
      }.freeze

      # avisos comuns do validador: texto em português, ou nil para não mostrar (ruído que não muda nada)
      WARNING_TEXTS = {
        /mandatory free shipping/i => "O Mercado Livre põe frete grátis neste anúncio (obrigatório nesta faixa de preço).",
        /has not mode me1/i => nil,
        /me2 adoption/i => nil
      }.freeze

      module_function

      # causes do ML (validação ou erro de criação) → [textos], só os bloqueantes; os avisos em warnings.
      def translate_causes(causes)
        errors = []
        warnings = []
        Array(causes).each do |c|
          c = c.to_h
          warning = c["type"].to_s == "warning"
          if warning && (hit = WARNING_TEXTS.find { |re, _| c["message"].to_s.match?(re) })
            warnings << hit[1] if hit[1]
            next
          end
          (warning ? warnings : errors) << translate_one(c["code"].to_s, c["message"].to_s, warning: warning)
        end
        { errors: errors.uniq, warnings: warnings.uniq }
      end

      def translate_one(code, message, warning: false)
        attr = message[/\[([A-Z0-9_]+)\]/, 1]
        base = CODES[code]
        return format(base, attr: attr_label(attr)) if base
        return message if message.match?(/\A(O|A|Os|As) .*(obrigat|campo|preench)/i) # o ML já respondeu em português

        prefix = warning ? "Aviso do Mercado Livre" : "O Mercado Livre recusou"
        case message
        when /family.?name cannot be blank|title.*(blank|empty)/i then "O título está vazio."
        when /seller_package/i then "As medidas ou o peso da embalagem não foram aceitos: use centímetros e gramas inteiros."
        when /title|family_name/i then "#{prefix} o título: #{message}"
        when /picture|image/i then "#{prefix} uma foto: #{message}"
        when /price/i then "#{prefix} o preço: #{message}"
        else "#{prefix}: #{message.presence || code}"
        end
      end

      # erro de uma escrita (Ml::Client::Error com o corpo da resposta) → texto
      TRANSIENT = "O Mercado Livre teve uma falha momentânea. Não há nada para corrigir: clique em Publicar de novo em alguns minutos."

      # falha do lado do ML (ou sem resposta): nada a corrigir no anúncio
      def transient?(error) = error.status.nil? || error.status.to_i == 429 || error.status.to_i >= 500

      def from_error(error)
        return TRANSIENT if error.status.to_i >= 500

        body = error.message.to_s.split(" — ", 2).last.to_s
        data = (JSON.parse(body) rescue nil)
        if data.is_a?(Hash)
          t = translate_causes(data["cause"])
          return t[:errors].join(" ") if t[:errors].any?
          return translate_one(data["error"].to_s, data["message"].to_s)
        end
        case error.status
        when 401, 403 then "O Mercado Livre não autorizou: a conta precisa ser autorizada de novo (ou falta permissão de escrita)."
        when 429 then "O Mercado Livre pediu para esperar (muitas chamadas). Tente de novo em alguns minutos."
        when nil then "Sem resposta do Mercado Livre agora. Tente de novo."
        else "O Mercado Livre recusou (#{error.status}): #{body.first(200)}"
        end
      end

      LABELS = { "BRAND" => "Marca", "MODEL" => "Modelo", "GTIN" => "EAN", "SELLER_SKU" => "SKU", "COLOR" => "Cor", "VOLTAGE" => "Voltagem",
                 "SIZE" => "Tamanho", "ITEM_CONDITION" => "Condição" }.freeze
      def attr_label(id) = id.nil? ? "confira a ficha técnica" : (id == "GTIN" ? "EAN (exigência do Mercado Livre para esta categoria)" : LABELS.fetch(id, id))
    end
  end
end
