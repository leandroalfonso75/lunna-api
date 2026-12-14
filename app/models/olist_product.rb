# Cópia local de um produto do Olist ERP, mantida pela sincronização
# (Olist::SyncProducts). A fonte da verdade continua sendo o Olist.
class OlistProduct < ApplicationRecord
  belongs_to :company

  # Busca da seção Produtos (14/12/2026): cada palavra precisa aparecer no nome, no SKU ou no EAN, em qualquer ordem,
  # sem diferenciar acento nem maiúscula; parte do SKU também acha ("cili" acha LS-MASC-CILI-BOCAR-PT).
  ACCENTS_FROM = "áàâãäéèêëíìîïóòôõöúùûüçñ".freeze
  ACCENTS_TO = "aaaaaeeeeiiiiooooouuuucn".freeze
  scope :search, lambda { |term|
    words = I18n.transliterate(term.to_s.downcase).split(/\s+/).compact_blank.first(8)
    next all if words.empty?

    fold = ->(col) { "translate(lower(coalesce(#{col}, '')), '#{ACCENTS_FROM}', '#{ACCENTS_TO}')" }
    words.reduce(all) do |rel, w|
      like = "%#{sanitize_sql_like(w)}%"
      rel.where("#{fold.('description')} LIKE :q OR #{fold.('sku')} LIKE :q OR #{fold.('gtin')} LIKE :q", q: like)
    end
  }
end
