# Exporta para o Olist um produto criado no Lunna (11/12/2026, autorizado pelo dono). Só com a confirmação na tela.
#
# - Antes de criar, procura o SKU no Olist: se já existe, não duplica; devolve o produto encontrado para o usuário
#   decidir vincular (`link: true`).
# - Cria com o mesmo formato que o Olist devolve no GET (POST /produtos), usando o mapa da edição
#   (OlistProductWriter::PATHS). Campos que o Olist não tem (títulos sugeridos, ficha técnica livre, marca/categoria/
#   fornecedor por nome, fotos locais...) ficam de fora: `preview` lista o que vai e o que não vai.
# - Estoque inicial vira um lançamento de balanço (POST /estoque/{id}) e custo vai em precoCusto.
# - Depois de exportado, o produto passa a ser do ERP (source "erp", erp_id): estoque e custo vêm de lá, como nos demais,
#   e ele sai do quadro "Criados no Lunna". Fica em erp_exports o registro (id, quando, quem, avisos).
# Sem retentativa automática (uma escrita por clique). LUNNA_ERP_WRITES=off (local) barra as escritas no cliente.
module Erp
  class OlistProductExport
    class Invalid < StandardError; end

    Result = Struct.new(:status, :product, :olist_id, :preview, :warnings, :existing, keyword_init: true)

    TYPES = { "simple" => "S", "variations" => "V", "kit" => "K" }.freeze
    IGNORED = {
      "titles" => "títulos sugeridos (são do Anunciar)", "technical_sheet" => "ficha técnica livre (vai na publicação do anúncio)",
      "brand" => "marca (o Olist pede o código dela)", "category" => "categoria (o Olist pede o código dela)",
      "supplier" => "fornecedor (o Olist pede o código dele)", "images" => "fotos (o Olist só recebe por endereço público)",
      "condition" => "condição (novo/usado)", "sale_format" => "formato de venda", "line" => "linha", "model" => "modelo"
    }.freeze

    def initialize(company, user:, client: nil)
      @company = company
      @user = user
      @client = client
    end

    def preview(product)
      check!(product)
      existing = find_existing(product.sku)
      sends = OlistProductWriter::PATHS.keys.select { |f| product.public_send(f).present? }.map { |f| Erp::CatalogEdit::LABELS[f] || f }
      sends += [ "Custo" ] if product.cost_price.present?
      sends += [ "Estoque inicial (#{product.initial_stock.to_f.to_i})" ] if product.initial_stock.to_f.positive?
      sends += [ "Variações (#{product.variations.size})" ] if product.variations.any?
      sends += [ "Componentes do kit (#{product.kit_components.map { |c| "#{c['quantity'].to_f.to_i} × #{c['sku']}" }.join(' + ')})" ] if product.kind == "kit" && product.kit_components.any?
      ignored = IGNORED.select { |k, _| k == "images" ? product.assets.any? { |a| a.kind == "foto" } : product.try(k).present? }.values
      warnings = []
      if product.kind == "kit"
        missing = product.kit_components.map { |c| c["sku"] } - component_erp_ids(product.kit_components).keys
        warnings << "Exporte primeiro para o ERP: #{missing.join(', ')}. Sem isso, o kit é criado sem a composição." if missing.any?
      end
      Result.new(status: existing ? "exists" : "ready", product: product, existing: existing,
                 preview: { sends: sends, ignored: ignored, warnings: warnings })
    end

    # link: o SKU já existe no Olist e o usuário escolheu vincular a ele (não cria nada).
    def call(product, link: false)
      check!(product)
      existing = find_existing(product.sku)
      if existing
        return Result.new(status: "exists", product: product, existing: existing) unless link

        return finish(product, existing[:id], [], linked: true)
      end

      created = client.create_product(body(product))
      olist_id = created["id"] || created.dig("produto", "id") or raise Invalid, "O Olist não devolveu o código do produto criado."
      warnings = []
      warnings += kit!(olist_id, product) if product.kind == "kit"
      warnings += stock!(olist_id, product)
      finish(product, olist_id, warnings, linked: false)
    rescue Olist::Client::Error => e
      raise Invalid, olist_reason(e)
    end

    # Motivo do Olist em português, sem o detalhe técnico do endereço.
    def self.reason_from(body)
      data = JSON.parse(body.to_s) rescue nil
      list = Array(data.is_a?(Hash) ? (data["detalhes"] || data["erros"] || data["errors"]) : nil).map { |d| d.is_a?(Hash) ? [ d["campo"], d["mensagem"] || d["message"] ].compact.join(": ") : d.to_s }
      msg = data.is_a?(Hash) ? (data["mensagem"] || data["message"]) : nil
      [ msg, list.compact_blank.join("; ") ].compact_blank.join(" — ").presence || body.to_s.first(300)
    end

    private

    def client = @client ||= Olist::Client.new(@company.olist_connection)

    # Código no Olist de cada componente: a cópia sincronizada do ERP ou o produto do Lunna já exportado.
    def component_erp_ids(comps)
      skus = Array(comps).map { |c| c["sku"] }
      ids = @company.olist_products.where(sku: skus).where.not(status: "E").pluck(:sku, :olist_id).to_h
      @company.catalog_products.where(sku: skus - ids.keys, erp_key: "olist").where.not(erp_id: nil).pluck(:sku, :erp_id).each { |s, id| ids[s] ||= id }
      ids
    end

    def olist_reason(e)
      return "A conexão com o Olist precisa ser refeita em Configurações › ERP." if e.status == 401
      return "O Olist não respondeu agora. Nada foi criado; tente de novo em alguns minutos." if e.status.nil? || e.status.to_i >= 500

      "O Olist recusou o cadastro (nada foi criado): #{self.class.reason_from(e.body)}"
    end

    def check!(product)
      raise Invalid, "Só produtos criados no Lunna são exportados por aqui." if product.from_erp?
      raise Invalid, "Conecte o Olist em Configurações › ERP antes de exportar." unless @company.olist_connection
      raise Invalid, "Informe o SKU do produto antes de exportar." if product.sku.blank?
      raise Invalid, "Informe o nome do produto antes de exportar." if product.name.blank?
    end

    def find_existing(sku)
      item = Array(client.products(codigo: sku)["itens"]).find { |i| i["sku"].to_s.casecmp?(sku.to_s) }
      item && { id: item["id"], sku: item["sku"], name: item["descricao"] }
    end

    # Mesmo formato do GET /produtos/{id} do Olist; só o que o Olist tem.
    def body(p)
      b = { "tipo" => TYPES.fetch(p.kind, "S"), "situacao" => "A", "sku" => p.sku, "descricao" => p.name, "unidade" => p.unit.presence || "UN",
            "precos" => { "preco" => p.price.to_f, "precoCusto" => p.cost_price.to_f } }
      OlistProductWriter::PATHS.each do |field, path|
        next if %w[name sku unit price].include?(field)

        v = p.public_send(field)
        next if v.blank? && v != false

        # mesmo formato da edição (palavras-chave em lista, NCM com pontos, números...); 11/12/2026: palavras-chave
        # iam como texto e o Olist recusou
        val = OlistProductWriter.erp_value(field, v)
        set(b, path, field == "icms_origin" ? val.to_s : val)
      end
      if p.kind == "variations"
        b["variacoes"] = p.variations.map do |v|
          { "sku" => v["sku"], "gtin" => v["gtin"].to_s, "precos" => { "preco" => (v["price"].presence || p.price).to_f },
            "grade" => v["attrs"].to_h.map { |k, val| { "chave" => k, "valor" => val } } }
        end
      end
      b
    end

    def set(hash, path, value)
      *parents, last = path
      node = parents.reduce(hash) { |h, k| h[k] ||= {} }
      node[last] = value
    end

    # Kit: a composição pelo código de cada componente no Olist (cópia sincronizada); sem o componente, avisa.
    def kit!(olist_id, p)
      comps = Array(p.kit_components)
      ids = component_erp_ids(comps)
      missing = comps.reject { |c| ids[c["sku"]] }.map { |c| c["sku"] }
      items = comps.filter_map { |c| { "produto" => { "id" => ids[c["sku"]] }, "quantidade" => c["quantity"].to_f } if ids[c["sku"]] }
      client.update_kit(olist_id, items) if items.any?
      missing.any? ? [ "Componentes do kit sem cadastro no Olist (ajuste lá): #{missing.join(', ')}" ] : []
    rescue Olist::Client::Error => e
      [ "A composição do kit não foi gravada: #{e.message.to_s.first(160)}" ]
    end

    # Estoque inicial: lançamento de balanço no produto (ou em cada variação, pelo SKU).
    def stock!(olist_id, p)
      if p.kind == "variations"
        created = client.product(olist_id)
        by_sku = Array(created["variacoes"]).to_h { |v| [ v["sku"], v["id"] ] }
        p.variations.filter_map do |v|
          next unless v["stock"].to_f.positive? && by_sku[v["sku"]]

          client.post_stock(by_sku[v["sku"]], type: "B", quantity: v["stock"].to_f, unit_price: p.cost_price.to_f, note: "Estoque inicial (Lunna)")
          nil
        rescue Olist::Client::Error => e
          "Estoque inicial de #{v['sku']} não lançado: #{e.message.to_s.first(120)}"
        end
      elsif p.initial_stock.to_f.positive?
        client.post_stock(olist_id, type: "B", quantity: p.initial_stock.to_f, unit_price: p.cost_price.to_f, note: "Estoque inicial (Lunna)")
        []
      else
        []
      end
    rescue Olist::Client::Error => e
      [ "Estoque inicial não lançado: #{e.message.to_s.first(160)}" ]
    end

    def finish(product, olist_id, warnings, linked:)
      product.update!(source: "erp", erp_key: "olist", erp_id: olist_id,
                      erp_exports: product.erp_exports.to_h.merge("olist" => { "id" => olist_id, "at" => Time.current.iso8601, "by" => @user&.name,
                                                                               "linked" => linked, "warnings" => warnings }))
      Result.new(status: linked ? "linked" : "created", product: product, olist_id: olist_id, warnings: warnings)
    end
  end
end
