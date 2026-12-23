# "Anunciar / Publicar" › Ficha técnica preenchida pela IA (01/12/2026, pedido do dono).
#
# Antes, só ia ao ML o item da ficha cujo nome era igual ao do campo da categoria ("Cor" = "Cor"); o resto ficava vazio
# e a tela mostrava só os obrigatórios. Agora, para TODOS os campos que o ML aceita na categoria (obrigatórios e mais
# relevantes primeiro):
#   1. ligação direta: item da ficha com o mesmo nome do campo (com número e unidade conferidos);
#   2. a IA (chave da plataforma, chamada paga registrada como "ficha", com o custo real) preenche o resto com o que o
#      Lunna sabe do produto: ficha técnica, descrição, nome, marca, modelo, linha, variações, medidas e peso.
# Regra do método do dono: evidência antes da persuasão. Só valores sustentados pelos dados do produto; nada deduzido
# (voltagem, potência, material, certificação...). Sem dado, o campo fica vazio; "não se aplica" só quando o próprio
# dado mostra que não se aplica. Cada valor guarda de onde veio (ficha, descrição, variação, nome, ERP).
# O código confere a resposta: campo existe na categoria, id da lista existe, unidade aceita, número válido.
# Nunca troca o que o usuário digitou. Campos de variação (cor, voltagem, tom...) ficam por variação.
module Catalog
  module Publishing
    class SpecFill
      class Error < StandardError; end

      SKIP = (MlPayload::AUTO_IDS + %w[GTIN EMPTY_GTIN_REASON SELLER_SKU AGID APGID LINE]).freeze
      NOT_APPLICABLE = "-1" # convenção do ML para "não se aplica"
      SOURCES = %w[ficha descricao variacao nome erp medidas].freeze

      PROMPT = <<~TXT.freeze
        Você preenche a ficha técnica de um anúncio do Mercado Livre Brasil a partir dos DADOS DO PRODUTO abaixo.
        Regras (evidência antes de persuasão):
        - Preencha um campo só quando o valor estiver nos dados do produto (ficha, descrição, nome, marca, modelo, variações,
          medidas). Não deduza nem "complete com o mais comum": voltagem, potência, material, certificação, quantidade,
          medidas e compatibilidades só se estiverem escritas nos dados.
        - Campo com lista de valores: escolha exatamente um da lista e devolva o id ("value_id"). Campo multivalorado: devolva
          os valores em "value_name" separados por vírgula.
        - Número com unidade: "número unidade" (ex.: "2100 W", "1.8 m"), com uma das unidades aceitas, convertendo se precisar.
        - Sim/Não: use o id de "Sim" ou "Não" da lista.
        - "Não se aplica" (value_id "-1") só quando os dados mostram que o campo não vale para este produto.
        - Campos marcados [variação] podem ter valor diferente em cada variação: devolva em "por_variacao".
        - Campos que dependem um do outro (ex.: formato de venda e quantidade de unidades/embalagens) vão juntos quando os
          dados sustentam os dois.
        - "fonte": de onde veio o valor: ficha, descricao, variacao, nome ou medidas.
        Responda só JSON:
        {"valores":{"ID":{"value_id":null,"value_name":"...","fonte":"descricao"}},
         "por_variacao":{"CHAVE_DA_VARIACAO":{"ID":{"value_id":null,"value_name":"...","fonte":"variacao"}}}}

        CAMPOS DA CATEGORIA
        %<fields>s

        DADOS DO PRODUTO
        %<facts>s
      TXT

      Result = Struct.new(:attributes, :per_variation, :summary, :cost, keyword_init: true)

      def self.call(pub, user:, router: nil) = new(pub, user, router).call

      def initialize(pub, user, router)
        @pub = pub
        @user = user
        @router = router
        @ctx = Context.new(pub.catalog_product, pub)
        @product = pub.catalog_product
      end

      def fields
        axis_ids = @pub.data["variation_attributes"].to_h.values
        # marca e modelo vão sozinhos quando o produto tem; sem eles, entram na ficha (a IA ou o usuário preenchem)
        skip = SKIP - [ @product.brand.blank? ? "BRAND" : nil, @product.model.blank? ? "MODEL" : nil ].compact
        Array(@pub.data.dig("category", "attributes"))
          .reject { |a| skip.include?(a["id"]) || a["value_type"] == "picture_id" || a["id"].to_s.match?(/ANVISA|CONAMA/) || axis_ids.include?(a["id"]) }
          .sort_by { |a| [ a["required"] ? 0 : 1, a["relevance"].to_i.nonzero? || 9, a["hidden"] ? 1 : 0 ] }
      end

      def call
        begin
          Ai::TextQuota.check!(@pub.company) # limite de gerações de texto do plano (23/12/2026)
        rescue Ai::TextQuota::Exceeded => e
          raise Error, e.message
        end
        current = @pub.data["ml_attributes"].to_h
        user_ids = current.reject { |_, v| %w[ia ficha].include?(v["source"].to_s) }.keys # o que o usuário digitou fica
        list = fields
        out = current.select { |id, _| user_ids.include?(id) }
        direct(list).each { |id, v| out[id] ||= v }
        todo = list.reject { |a| out.key?(a["id"]) }
        per_variation = {}
        cost = 0.0
        if todo.any?
          data, cost = ask(todo)
          by_id = list.index_by { |a| a["id"] }
          data["valores"].to_h.each do |id, v|
            next if out.key?(id) || !by_id[id] # campo inventado ou do usuário
            val = validate(by_id[id], v) and out[id] = val
          end
          if @ctx.variations?
            keys = @ctx.slots.map { |s| s[:key] }
            data["por_variacao"].to_h.slice(*keys).each do |slot, vals|
              vals.to_h.each do |id, v|
                attr = by_id[id]
                next unless attr && attr["variation"] && !user_ids.include?(id)
                val = validate(attr, v) and (per_variation[slot] ||= {})[id] = val
              end
            end
          end
        end
        filled = out.keys & list.map { |a| a["id"] }
        filled_any = filled | per_variation.values.flat_map(&:keys)
        missing = list.select { |a| a["required"] && !filled_any.include?(a["id"]) }.map { |a| a["name"] }
        summary = { "category_id" => @pub.data.dig("category", "id"), "at" => Time.current.iso8601, "total" => list.size,
                    "filled" => filled_any.size, "empty" => list.size - filled_any.size, "missing_required" => missing, "cost_usd" => cost.round(6) }
        Result.new(attributes: out, per_variation: per_variation, summary: summary, cost: cost)
      end

      private

      # item da ficha com o mesmo nome do campo
      def direct(list)
        by_name = list.index_by { |a| MlPayload.norm(a["name"]) }
        sheet = Array(@pub.data["technical_sheet"].presence || @product.technical_sheet)
        sheet.each_with_object({}) do |row, h|
          attr = by_name[MlPayload.norm(row["name"])] or next
          val = validate(attr, { "value_name" => row["value"], "fonte" => "ficha" }) or next
          h[attr["id"]] = val.merge("source" => "ficha")
        end
      end

      def ask(todo)
        cfg = Catalog::Images::Config.new(@pub.company)
        router = @router || Catalog::Images::OpenRouter.new(cfg.key)
        data, cost = router.json(cfg.check_model, format(PROMPT, fields: describe(todo), facts: facts), [], max_tokens: 4000)
        CatalogImageGeneration.create!(company: @pub.company, user: @user, catalog_product: @product, purpose: "ficha", model: cfg.check_model,
                                       key_source: cfg.key_source, status: data.present? ? "conferida" : "falhou", cost_usd: cost)
        raise Error, "A IA não devolveu a ficha. Tente de novo." if data.blank?

        [ data, cost.to_f ]
      rescue Catalog::Images::Config::Error, Catalog::Images::OpenRouter::Error => e
        raise Error, e.message
      end

      def describe(todo)
        todo.map do |a|
          vals = Array(a["values"]).first(80).map { |v| "#{v['id']}=#{v['name']}" }.join(" | ")
          units = Array(a["units"]).join(", ")
          flags = [ a["required"] ? "obrigatório" : nil, a["multivalued"] ? "multivalorado" : nil, a["variation"] ? "variação" : nil ].compact
          "- #{a['id']} (#{a['name']}; #{a['value_type']}#{flags.any? ? "; #{flags.join(', ')}" : ''})" \
            "#{units.present? ? " unidades: #{units}" : ''}#{vals.present? ? " valores: #{vals}" : ''}"
        end.join("\n")
      end

      def facts
        p = @product
        d = @pub.data
        lines = [ "Nome: #{p.name}", "Marca: #{p.brand.presence || '—'} · Linha: #{p.line.presence || '—'} · Modelo: #{p.model.presence || '—'}",
                  "Categoria: #{d.dig('category', 'path').presence || p.category}", "Condição: #{p.condition}",
                  p.sale_format == "unidade" ? "Formato de venda: unidade (cada anúncio vende 1 unidade, 1 embalagem)" : "Formato de venda: #{p.sale_format}" ]
        sheet = Array(d["technical_sheet"].presence || p.technical_sheet).map { |r| "#{r['name']}: #{r['value']}" }
        lines << "Ficha técnica: #{sheet.join('; ')}" if sheet.any?
        if @ctx.variations?
          lines << "Variações (chave: valores): " + @ctx.slots.map { |s| "#{s[:key]}: #{s[:attrs].map { |k, v| "#{k}=#{v}" }.join(', ')}" }.join(" | ")
        end
        pk = d["package"].to_h
        lines << "Embalagem: #{pk['width']}x#{pk['height']}x#{pk['length']} cm, #{pk['weight']} kg" if pk["width"].present?
        lines << "Peso líquido: #{p.weight_net.to_f} kg" if p.weight_net.to_f.positive?
        lines << "Garantia: #{p.warranty}" if p.warranty.present?
        lines << "Descrição: #{(d['description'].presence || p.description).to_s.squish.first(4000)}"
        lines << "Títulos do anúncio: #{d['listings'].to_a.map { |l| l['title'] }.compact_blank.join(' | ')}"
        lines.join("\n")
      end

      # confere um valor da IA (ou da ficha) contra o campo do ML; nil = descarta
      def validate(attr, v)
        v = v.to_h
        id = v["value_id"].to_s.strip.presence
        name = v["value_name"].is_a?(Array) ? v["value_name"].join(", ") : v["value_name"].to_s.squish.presence
        source = SOURCES.include?(v["fonte"].to_s) ? v["fonte"].to_s : "descricao"
        base = { "source" => "ia", "origin" => source }
        return base.merge("value_id" => NOT_APPLICABLE) if id == NOT_APPLICABLE

        values = Array(attr["values"])
        if values.any? && !attr["multivalued"]
          hit = values.find { |x| x["id"].to_s == id } || values.find { |x| MlPayload.norm(x["name"]) == MlPayload.norm(name) }
          return base.merge("value_id" => hit["id"].to_s, "value_name" => hit["name"]) if hit
          return nil if attr["value_type"].in?(%w[list boolean]) # lista fechada: só valores da lista

          return name ? base.merge("value_name" => name.first(255)) : nil
        end
        return nil if name.blank?

        case attr["value_type"]
        when "number"
          n = name.tr(",", ".")[/-?\d+(\.\d+)?/] or return nil
          base.merge("value_name" => n)
        when "number_unit"
          m = name.tr(",", ".").match(/(-?\d+(?:\.\d+)?)\s*([^\d\s].*)?\z/) or return nil
          unit = m[2].to_s.strip
          units = Array(attr["units"])
          unit = units.find { |u| u.casecmp?(unit) } || (units.size == 1 && unit.blank? ? units.first : nil)
          return nil unless unit

          base.merge("value_name" => "#{m[1]} #{unit}")
        else
          base.merge("value_name" => name.first(255))
        end
      end
    end
  end
end
