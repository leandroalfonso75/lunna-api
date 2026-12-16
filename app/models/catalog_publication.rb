# "Anunciar / Publicar" (30/11/2026): rascunho e resultado da publicação de um produto do Lunna num canal de venda.
# Hoje o canal é o Mercado Livre; outro canal entra como mais uma chave em CHANNELS e um publicador próprio.
#
# data (o que o usuário preenche; o rascunho fica salvo para voltar depois):
#   account_id, category { id, name, path, domain_id, max_title_length, required: [...] },
#   listings [ { key, title, price, type (classico|premium), eans { slot_key => EAN } } ],
#   description, technical_sheet [ {name, value} ], ml_attributes { ATTR_ID => { value_id, value_name, source, origin } }
#   (source: usuario | ficha | ia; origin: de onde veio o valor), ml_variation_attributes { slot => { ATTR_ID => {...} } },
#   spec_fill (resumo do último preenchimento da ficha pela IA, por categoria; gravado pelo servidor),
#   variation_attributes { eixo => ATTR_ID }, package { width, height, length, weight, extra, final {...} },
#   shipping { free, flex, pickup }, warranty { type, time, unit }, regulatory { anvisa, anvisa_na, conama, conama_na },
#   promotion { mode (margin|price), min_margin_pct, max_margin_pct, min_price, max_price, no_automation } — as mesmas regras
#     da seção Promoções (vazio = a margem padrão da empresa), gravadas nos anúncios publicados (MlPromotionSetting),
#   quantity_set (o usuário já disse quantos anúncios vai publicar), photos { slot_key => { order: [ids], off: [ids] } }
# slot = variação do produto (key dela) ou "_" no produto sem variações.
#
# results { listing_key => { status, error, items { slot_key => { id, permalink, status } }, started_at, finished_at } }
class CatalogPublication < ApplicationRecord
  CHANNELS = { "mercado_livre" => "Mercado Livre" }.freeze
  STATUSES = %w[rascunho publicando publicado parcial erro].freeze
  LISTING_TYPES = { "classico" => "gold_special", "premium" => "gold_pro" }.freeze
  LISTING_TYPE_LABELS = { "classico" => "Clássico", "premium" => "Premium" }.freeze
  WARRANTY_TYPES = %w[vendedor fabrica sem].freeze
  WARRANTY_UNITS = %w[dias meses anos].freeze
  MAX_LISTINGS = 30
  SIMPLE_SLOT = "_"

  belongs_to :company
  belongs_to :catalog_product
  belongs_to :ml_account, optional: true
  belongs_to :created_by, class_name: "User", optional: true
  belongs_to :published_by, class_name: "User", optional: true

  validates :channel, inclusion: { in: CHANNELS.keys }
  validates :status, inclusion: { in: STATUSES }

  def listings = Array(data["listings"])
  def editable? = %w[rascunho erro parcial].include?(status)

  # Variações do produto que viram itens do anúncio (no produto sem variações, uma só: "_").
  def self.slots(product)
    if product.has_variations? && product.variations.any?
      product.variations.map do |v|
        name = product.variation_axes.map { |a| v["attrs"][a] }.compact_blank.join(" / ")
        { key: v["key"], name: name.presence || v["sku"].to_s, sku: v["sku"], gtin: v["gtin"], attrs: v["attrs"], price: v["price"] }
      end
    else
      [ { key: SIMPLE_SLOT, name: nil, sku: product.sku, gtin: product.gtin, attrs: {}, price: nil } ]
    end
  end

  # Limpa o que chega da tela (ou da planilha): só os campos conhecidos, nos tipos certos.
  # Publicar em várias contas (14/12/2026): um rascunho por conta, ligados por data["group"]. O que é comum (categoria,
  # ficha, descrição, fotos, medidas, garantia...) vale para todas; o que é de cada conta fica em cada rascunho.
  PER_ACCOUNT_KEYS = %w[account_id listings skus shipping promotion quantity_set group replicated_from].freeze

  def group_id = data.to_h["group"].presence

  # rascunhos do mesmo grupo (inclui este), na ordem de criação
  def group
    return [ self ] unless group_id

    self.class.where(company_id: company_id, catalog_product_id: catalog_product_id).where("data->>'group' = ?", group_id).order(:id).to_a
  end

  # leva o que é comum deste rascunho para os outros do grupo que ainda dá para mudar
  def propagate_common!
    common = data.except(*PER_ACCOUNT_KEYS, "spec_fill")
    group.each do |other|
      next if other.id == id || !other.editable?

      other.update!(data: other.data.merge(common))
    end
  end

  def self.clean(raw, product, current = {})
    raw = raw.to_h.deep_stringify_keys
    keys = slots(product).map { |s| s[:key] }
    out = current.deep_dup
    out["account_id"] = raw["account_id"].presence if raw.key?("account_id")
    if raw.key?("listings")
      out["listings"] = Array(raw["listings"]).first(MAX_LISTINGS).map do |l|
        l = l.to_h
        eans = l["eans"].to_h.slice(*keys).transform_values { |e| e.to_s.gsub(/\s/, "").presence }.compact
        { "key" => l["key"].to_s.presence || SecureRandom.hex(4), "title" => l["title"].to_s.squish.first(120),
          "price" => money(l["price"]), "type" => LISTING_TYPES.key?(l["type"].to_s) ? l["type"].to_s : "classico", "eans" => eans }
      end
    end
    out["description"] = raw["description"].to_s.gsub("\r\n", "\n").strip.first(50_000) if raw.key?("description")
    # SKU próprio desta publicação (outra conta pode usar outro SKU); vazio = o do produto
    out["skus"] = raw["skus"].to_h.slice(*keys).transform_values { |v| v.to_s.strip.first(60).presence }.compact if raw.key?("skus")
    # 15/12/2026 (pedido do dono): variações sem estoque vão com 1 unidade e o Lunna zera no ML logo depois de publicar
    out["stock_one_then_zero"] = ActiveModel::Type::Boolean.new.cast(raw["stock_one_then_zero"]) == true if raw.key?("stock_one_then_zero")
    # estoque a publicar informado na conferência, por variação (só neste anúncio; não muda o Lunna/ERP nem é zerado depois)
    if raw.key?("publish_stock")
      out["publish_stock"] = raw["publish_stock"].to_h.slice(*keys).transform_values { |v| Integer(v.to_s.strip, exception: false) }
                                                .select { |_, v| v && v.positive? }.transform_values { |v| [ v, 99_999 ].min }
    end
    if raw.key?("technical_sheet")
      out["technical_sheet"] = Array(raw["technical_sheet"]).filter_map do |r|
        n = r.to_h["name"].to_s.squish
        v = r.to_h["value"].to_s.squish
        { "name" => n, "value" => v } if n.present? && v.present?
      end
    end
    out["ml_attributes"] = clean_attrs(raw["ml_attributes"]) if raw.key?("ml_attributes")
    if raw.key?("ml_variation_attributes")
      out["ml_variation_attributes"] = raw["ml_variation_attributes"].to_h.slice(*keys).transform_values { |v| clean_attrs(v) }
    end
    out["variation_attributes"] = raw["variation_attributes"].to_h.transform_values { |v| v.to_s.upcase.presence }.compact if raw.key?("variation_attributes")
    if raw.key?("package")
      p = raw["package"].to_h
      f = p["final"].to_h
      out["package"] = { "width" => int(p["width"]), "height" => int(p["height"]), "length" => int(p["length"]), "weight" => num(p["weight"]),
                         "extra" => bool(p["extra"]),
                         "final" => { "width" => int(f["width"]), "height" => int(f["height"]), "length" => int(f["length"]), "weight" => num(f["weight"]) } }
    end
    if raw.key?("shipping")
      s = raw["shipping"].to_h
      out["shipping"] = { "free" => bool(s["free"]), "flex" => bool(s["flex"]), "pickup" => bool(s["pickup"]) }
    end
    if raw.key?("warranty")
      w = raw["warranty"].to_h
      out["warranty"] = { "type" => WARRANTY_TYPES.include?(w["type"].to_s) ? w["type"].to_s : nil, "time" => int(w["time"]),
                          "unit" => WARRANTY_UNITS.include?(w["unit"].to_s) ? w["unit"].to_s : "meses" }
    end
    if raw.key?("regulatory")
      r = raw["regulatory"].to_h
      out["regulatory"] = { "anvisa" => r["anvisa"].to_s.strip.first(60), "anvisa_na" => bool(r["anvisa_na"]),
                            "conama" => r["conama"].to_s.strip.first(60), "conama_na" => bool(r["conama_na"]) }
    end
    if raw.key?("promotion")
      pr = raw["promotion"].to_h
      mode = pr["mode"].to_s == "price" ? "price" : "margin"
      out["promotion"] = { "mode" => mode, "no_automation" => bool(pr["no_automation"]),
                           "min_margin_pct" => mode == "margin" ? num(pr["min_margin_pct"]) : nil, "max_margin_pct" => mode == "margin" ? num(pr["max_margin_pct"]) : nil,
                           "min_price" => mode == "price" ? money(pr["min_price"]) : nil, "max_price" => mode == "price" ? money(pr["max_price"]) : nil }
    end
    out["quantity_set"] = bool(raw["quantity_set"]) if raw.key?("quantity_set")
    if raw.key?("photos")
      out["photos"] = raw["photos"].to_h.slice(*keys).to_h do |k, v|
        v = v.to_h
        [ k, { "order" => Array(v["order"]).map(&:to_i).uniq.first(2000), "off" => Array(v["off"]).map(&:to_i).uniq.first(2000) } ] # 15/12/2026: produto com centenas de fotos gerais
      end
    end
    out.delete("notes")
    out
  end

  # campos do ML: valor (id da lista e/ou texto), quem preencheu (usuario | ficha | ia) e de onde veio
  def self.clean_attrs(raw)
    raw.to_h.to_h do |id, v|
      v = v.to_h
      source = %w[usuario ficha ia].include?(v["source"].to_s) ? v["source"].to_s : "usuario"
      [ id.to_s.upcase.gsub(/[^A-Z0-9_]/, ""), { "value_id" => v["value_id"].to_s.presence, "value_name" => v["value_name"].to_s.squish.presence,
                                                  "source" => source, "origin" => v["origin"].to_s.presence }.compact ]
    end.reject { |id, v| id.blank? || (v["value_id"].nil? && v["value_name"].nil?) }
  end

  def self.money(v)
    return nil if v.blank?

    s = v.to_s.strip.delete("R$ ")
    s = s.delete(".").tr(",", ".") if s.include?(",")
    f = Float(s, exception: false)
    f&.round(2)
  end

  def self.int(v) = v.blank? ? nil : Float(v.to_s.tr(",", "."), exception: false)&.round
  def self.num(v) = v.blank? ? nil : Float(v.to_s.tr(",", "."), exception: false)
  def self.bool(v) = ActiveModel::Type::Boolean.new.cast(v) || false

  def self.date(v)
    return nil if v.blank?

    Date.iso8601(v.to_s.first(10)).iso8601
  rescue Date::Error
    nil
  end
end
