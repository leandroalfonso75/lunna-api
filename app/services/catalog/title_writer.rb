# Títulos e palavras-chave do produto (18/12/2026, pedido do dono), a partir das buscas reais (Catalog::SearchTerms):
#   - todo título sugerido tem de TITLE_MIN a TITLE_MAX caracteres (55 a 60, contando espaços), conferido pelo código:
#     o que vier curto é completado com termos confirmados do produto, sem cortar nem repetir palavra; o que não couber é
#     pedido de novo à IA. Título fora da faixa nunca é sugerido;
#   - as palavras-chave são só termos que apareceram nas buscas (a IA escolhe os que servem para o produto, sem marcas de
#     outras empresas), na ordem de relevância.
# => { titles:, keywords:, research:, warnings: }
module Catalog
  class TitleWriter
    COUNT = 4
    ROUNDS = 3
    MIN = CatalogProduct::TITLE_MIN
    MAX = CatalogProduct::TITLE_MAX
    MAX_KEYWORDS = 15
    DANGLING = %w[de da do das dos com para por e em no na sem a o].freeze
    BANNED = /\b(frete|gr[aá]tis|promo[cç][aã]o|oferta|desconto|barato|imperd[ií]vel|pronta entrega|envio|lan[cç]amento|mais vendido)\b|[!*|\/;:]/i

    SEEDS_PROMPT = <<~TXT.freeze
      Você conhece como o brasileiro busca produtos no Mercado Livre e no Google. Para o produto informado, escreva 6 buscas
      em minúsculas, com acento: as 3 ou 4 primeiras são os nomes mais comuns do TIPO de produto, com no máximo 2 palavras,
      sem marca (inclua sinônimos usados no Brasil; ex.: "secador de cabelo", "secador profissional"); as outras, o tipo com a
      marca. Sem cor, tom, tamanho ou outra variação. Responda só JSON: {"buscas": ["", ""]}
    TXT

    SYSTEM = <<~TXT.freeze
      Você escreve títulos de anúncios para o Mercado Livre Brasil e escolhe palavras-chave, usando as buscas reais recebidas.

      1. "palavras_chave": os NÚMEROS das buscas da lista que servem para ESTE produto, da mais para a menos importante
         (até %<keywords>d). Deixe de fora buscas de outro tipo de produto, perguntas, lojas, e cor, tom,
         versão ou atributo que o produto não tem. Em "outras_marcas", os números das buscas que citam marca de outra empresa (nunca entram).
      2. "titulos": %<ask>d títulos, cada um com %<min>d a %<max>d caracteres contando espaços. Use o máximo do espaço.
         - comece pelas buscas mais relevantes que servem para o produto e junte as palavras delas sem repetir nenhuma;
         - depois complete com marca e características confirmadas que o comprador também busca;
         - diferentes entre si na ordem das palavras e no foco; só fatos dos dados do produto, nada inventado;
         - sem o nome de nenhuma variação (cor, tom, tamanho...): o anúncio é um só e vende todas;
         - sem marca de outra empresa, sem preço, frete, promoção, símbolos ou palavra cortada; escreva com Iniciais Maiúsculas;
         - não termine com preposição.
      3. "complementos": até 12 palavras ou expressões curtas (3 a 14 caracteres), confirmadas nos dados do produto, que
         poderiam completar um título curto, das mais para as menos buscadas, sem nome de variação.
      Responda só JSON: {"palavras_chave": [1, 2], "outras_marcas": [3], "titulos": ["", ""], "complementos": ["", ""]}
    TXT

    def self.call(product, seeds: nil, ml_client: nil, http: nil, chat: Ai::JsonChat) = new(product, seeds, ml_client, http, chat).call

    def initialize(product, seeds, ml_client, http, chat)
      @product = product
      @seeds = Array(seeds).map(&:to_s).compact_blank
      @ml_client = ml_client
      @http = http
      @chat = chat
    end

    def call
      @seeds = ask_seeds if @seeds.empty?
      research = SearchTerms.call(@seeds, ml_client: @ml_client, http: @http)
      titles = []
      refused = []
      picked = nil
      ROUNDS.times do
        data = ask(research.terms, titles, refused)
        picked ||= pick(data, research.terms)
        extras = Array(data["complementos"]).map { |x| x.to_s.squish }.compact_blank
        Array(data["titulos"]).each do |raw|
          break if titles.size >= COUNT

          fixed = prepare(raw, extras)
          reason = reject_reason(fixed, titles)
          reason ? refused << "#{fixed} (#{reason})" : titles << fixed
        end
        break if titles.size >= COUNT
      end
      Array(picked).each { |t| t["used"] = true }
      { titles: titles, keywords: keywords_text(picked, research.terms), warnings: warnings(research, titles),
        research: { "terms" => research.terms.first(40), "seeds" => research.seeds, "at" => Time.current.iso8601 } }
    end

    # Completa o título curto com 1 a 3 termos confirmados, até ficar na faixa; sem jeito, devolve como veio.
    def self.complete(text, extras, min: MIN, max: MAX)
      return text if text.blank? || text.size >= min

      words = ->(t) { (SearchTerms.norm(t).split - SearchTerms::STOP).map { |w| w.size > 3 ? w.delete_suffix("s") : w } } # singular e plural contam como a mesma
      # o complemento entra com a mesma grafia do título (Iniciais Maiúsculas)
      extras = extras.map { |x| x.split.map { |w| DANGLING.include?(w) || w.match?(/\d/) ? w : w[0].upcase + w[1..] }.join(" ") }
      free = extras.select { |x| (words.(x) & words.(text)).empty? }.first(12)
      (1..3).each do |n|
        options = free.combination(n).select { |c| c.flat_map(&words).tally.values.all? { |v| v == 1 } }
                      .map { |c| "#{text} #{c.join(' ')}" }.select { |t| t.size.between?(min, max) }
        return options.max_by(&:size) if options.any?
      end
      text
    end

    def reject_reason(text, taken = [])
      return "vazio" if text.blank?
      return "#{text.size} caracteres, precisa ter de #{MIN} a #{MAX}" unless text.size.between?(MIN, MAX)
      return "palavra repetida" if repeated?(text)
      return "termo ou símbolo não permitido" if text.match?(BANNED)
      return "termina com preposição" if DANGLING.include?(norm(text).split.last) && !norm(text).match?(/vitamina [a-e]\z/)
      return "igual a outro título" if taken.any? { |t| words(t).sort == words(text).sort }
      return "cita o valor de uma variação" if cites_variation?(text)

      nil
    end

    # Título todo em maiúsculas (a IA às vezes copia o estilo da embalagem) vira Iniciais Maiúsculas; nome, marca e modelo do
    # cadastro mantêm a própria grafia (ex.: SCN-01), e unidades a usual (9g, 2000W, 220V).
    def tidy_case(text)
      return text if text.blank? || text != text.upcase

      known = [ @product.name, @product.brand, @product.line ].compact.join(" ").split.reject { |w| w == w.upcase && w.match?(/\A\p{L}{4,}\z/) }
                                                              .index_by(&:upcase)
      text.split.each_with_index.map do |w, i|
        next known[w] if known[w]
        next w.downcase if i.positive? && DANGLING.include?(w.downcase)
        next w.downcase if w.match?(/\A\d+([.,]\d+)?(G|KG|MG|ML|L|CM|MM|M)\z/)
        next w if w.match?(/\d/)

        w.capitalize
      end.join(" ")
    end

    # o título vale para o produto todo: não fixa o valor de uma variação (Catalog::TitleVariation)
    def cites_variation?(text) = TitleVariation.in_product(@product, text).present?

    # título pronto para conferir: maiúsculas certas, sem variação e completado até a faixa
    def prepare(raw, extras, min: MIN, max: MAX)
      text = TitleVariation.strip(@product, tidy_case(raw.to_s.squish.delete_suffix(".")))
      self.class.complete(text, extras.reject { |x| cites_variation?(x) }, min: min, max: max)
    end

    private

    def norm(text) = SearchTerms.norm(text)
    def words(text) = norm(text).split - SearchTerms::STOP
    def repeated?(text) = words(text).map { |w| w.size > 3 ? w.delete_suffix("s") : w }.tally.values.any? { |c| c > 1 }

    def ask_seeds
      data = @chat.call(@product.company, system: SEEDS_PROMPT, user: facts, max_tokens: 400, feature: "palavras_chave")
      Array(data["buscas"]).map(&:to_s).compact_blank.presence || [ @product.name.to_s ]
    end

    def ask(terms, titles, refused)
      ask = [ (COUNT - titles.size) * 2, 4 ].max
      user = <<~TXT
        #{facts}

        BUSCAS REAIS (da mais para a menos relevante):
        #{terms.each_with_index.map { |t, i| "#{i + 1}. #{t['term']} [#{sources(t)}]" }.join("\n").presence || '(nenhuma fonte respondeu: em "palavras_chave" devolva [])'}
        #{"\nTÍTULOS JÁ ACEITOS (não repetir): #{titles.join(' | ')}" if titles.any?}
        #{"\nTÍTULOS RECUSADOS, corrija o motivo:\n#{refused.last(8).join("\n")}" if refused.any?}
      TXT
      @chat.call(@product.company, system: format(SYSTEM, keywords: MAX_KEYWORDS, ask: ask, min: MIN, max: MAX), user: user,
                 max_tokens: 2000, feature: "titulos_produto")
    end

    def sources(t) = [ t["ml"] && "Mercado Livre #{t['ml']}º", t["google"] && "Google #{t['google']}º" ].compact.join(", ")

    def facts
      p = @product
      lines = [ "PRODUTO: #{p.name}", "Marca: #{p.brand.presence || '—'} · Linha: #{p.line.presence || '—'} · Modelo: #{p.model.to_s.first(80).presence || '—'}",
                "Categoria: #{p.category.presence || '—'}" ]
      lines << "Formato de venda: #{p.sale_format}" if p.sale_format != "unidade"
      names = TitleVariation.names_of(p).compact_blank.uniq
      lines << "Variações (#{p.variation_axes.join(', ')}), NUNCA citar no título (podem ser palavra-chave): #{names.join(', ')}" if names.any?
      sheet = Array(p.technical_sheet).filter_map { |r| "#{r['name']}: #{r['value']}" if r["value"].present? }
      lines << "Ficha técnica: #{sheet.join('; ').first(2000)}" if sheet.any?
      lines << "Descrição: #{p.description.to_s.squish.first(2000)}" if p.description.present?
      lines.join("\n")
    end

    # só números da lista entram: a IA escolhe, não inventa; a ordem final é a da relevância medida
    def pick(data, terms)
      at = ->(list) { Array(list).filter_map { |n| Integer(n, exception: false) }.select { |n| n.between?(1, terms.size) }.map { |n| n - 1 }.uniq }
      (at.(data["palavras_chave"]) - at.(data["outras_marcas"])).first(MAX_KEYWORDS).sort.map { |i| terms[i] }
        .uniq { |t| words(t["term"]).sort } # as mesmas palavras em outra ordem contam como uma
    end

    def keywords_text(picked, terms)
      return nil if terms.empty? || picked.blank? # sem busca medida, o texto do rascunho fica como está (com aviso)

      picked.map { |t| t["term"] }.join(", ")
    end

    def warnings(research, titles)
      list = research.warnings.dup
      list << "Nenhuma fonte de buscas respondeu: as palavras-chave não foram medidas. Tente refazer mais tarde." if research.terms.empty?
      list << "A IA só conseguiu #{titles.size} de #{COUNT} títulos entre #{MIN} e #{MAX} caracteres." if titles.size < COUNT
      list
    end
  end
end
