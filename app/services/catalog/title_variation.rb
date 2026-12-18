# O título não pode citar o nome de uma variação (decisão do dono, 18/12/2026): o anúncio é um só e vende todas. Vale só
# para o título (nas palavras-chave pode) e só com mais de uma variação. Uma regra para todos os caminhos: Criar Produto com
# IA, "Refazer títulos", Anunciar (sugestão, preenchimento e conferência) e replicar.
#   - compara sem acento nem maiúsculas, por palavra inteira: o valor completo ("Rosado Quente"), cada parte de um valor
#     composto ("BR39 - Rosado Quente") e o código com número ("BR39");
#   - marca e linha não contam: "Boca Rosa" não é a cor "Rosa".
module Catalog
  module TitleVariation
    module_function

    def names_of(product) = product.variations.size > 1 ? product.variations.flat_map { |v| v["attrs"].to_h.values } : []

    # valor citado (como está no cadastro), ou nil
    def cited(title, names, brand: nil, line: nil)
      text = plain(title)
      [ brand, line ].map { |x| norm(x) }.compact_blank.each { |b| text = text.gsub(" #{b} ", " | ") }
      names.each { |name| return name.to_s if forms(name).any? { |f| text.include?(" #{f} ") } }
      nil
    end

    def in_product(product, title) = cited(title, names_of(product), brand: product.brand, line: product.line)

    # tira os valores citados (e o "Tom"/"Cor" logo antes), mantendo o resto do título como está
    def strip(product, title)
      words = title.to_s.split
      protected_at = [ product.brand, product.line ].compact_blank.flat_map { |b| spans(words, norm(b).split) }
      axes = (product.variation_axes + %w[cor tom tamanho voltagem]).map { |a| norm(a) }
      drop = names_of(product).flat_map { |n| forms(n) }.uniq.flat_map do |f|
        spans(words, f.split).reject { |r| (r & protected_at.flatten).any? }.flat_map do |r|
          before = r.first - 1
          before >= 0 && axes.include?(norm(words[before])) ? [ before ] + r : r
        end
      end
      words.each_with_index.reject { |_, i| drop.include?(i) }.map(&:first).join(" ").gsub(/\s+[-–,]+(?=\s|\z)/, "").squish
    end

    def norm(text) = I18n.transliterate(text.to_s).downcase.gsub(/[^a-z0-9 ]/, " ").squish
    def plain(text) = " #{norm(text)} "

    def forms(name)
      full = norm(name)
      parts = name.to_s.split(%r{\s+-\s+|\s*[/|,;]\s*}).map { |p| norm(p) }
      code = full.split.first.to_s
      ([ full ] + parts.select { |p| p.size >= 3 } + [ (code if code.size >= 3 && code.match?(/\d/) && code.match?(/[a-z]/)) ]).compact_blank.uniq
    end

    # posições em que a sequência de palavras aparece
    def spans(words, seq)
      return [] if seq.empty?

      plain_words = words.map { |w| norm(w) }
      (0..plain_words.size - seq.size).select { |i| plain_words[i, seq.size] == seq }.map { |i| (i...(i + seq.size)).to_a }
    end
  end
end
