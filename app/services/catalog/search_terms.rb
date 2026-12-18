# Buscas reais dos compradores para um produto (18/12/2026, pedido do dono): base dos títulos e das palavras-chave.
#   - Mercado Livre: as buscas em alta da categoria (/trends/MLB/{categoria}, API oficial, na ordem do ML). Categoria sem
#     lista própria usa a da categoria acima. Só entram as que têm a ver com o produto (alguma palavra em comum);
#   - Google: o que as pessoas completam na busca a partir dos termos do produto (sugestões do Google Brasil, na ordem dele).
# Nenhuma das duas fontes informa o volume de buscas: a relevância é pela posição em cada lista, por quantas vezes o
# termo aparece e por quantas outras buscas partem dele. Só leitura; fonte fora do ar não trava (segue com a outra e avisa).
module Catalog
  class SearchTerms
    GOOGLE = "https://suggestqueries.google.com/complete/search".freeze
    MAX_SEEDS = 8
    MAX_TERMS = 60
    STOP = %w[de da do das dos com para por e em no na o a os as um uma ml kg un].freeze

    Result = Struct.new(:terms, :seeds, :warnings, keyword_init: true)

    def self.call(seeds, ml_client: nil, http: nil) = new(seeds, ml_client, http).call
    def self.norm(text) = I18n.transliterate(text.to_s).downcase.gsub(/[^a-z0-9 ]/, " ").squish

    def initialize(seeds, ml_client, http)
      list = Array(seeds).map { |s| s.to_s.squish.downcase.first(60) }.compact_blank
      # começa pelos nomes curtos do tipo de produto ("pó compacto", "secador de cabelo"), que são as buscas mais amplas
      @seeds = (list.map { |s| head(s) } + list).uniq { |s| norm(s) }.first(MAX_SEEDS)
      @ml_client = ml_client
      @http = http || Faraday.new { |f| f.options.timeout = 6; f.options.open_timeout = 4 }
      @found = {}
      @warnings = []
    end

    def call
      return Result.new(terms: [], seeds: [], warnings: []) if @seeds.empty?

      google
      trends
      spell!
      # termo que é a base de várias outras buscas ("pó compacto" em "pó compacto boca rosa"...) é mais amplo: pesa mais
      keys = @found.keys
      @found.each { |key, t| t["base"] = keys.count { |k| k != key && " #{k} ".include?(" #{key} ") } }
      terms = @found.values.map { |t| t.merge("score" => score(t)) }
                    .sort_by { |t| [ -t["score"], t["term"].split.size, t["term"] ] }.first(MAX_TERMS)
      terms.each { |t| t["level"] = level(t["score"]) }
      Result.new(terms: terms, seeds: @seeds, warnings: @warnings)
    end

    private

    def norm(text) = self.class.norm(text)

    # as duas primeiras palavras com sentido (com a preposição do meio)
    def head(seed)
      out = []
      seed.split.each do |w|
        out << w
        break if out.count { |x| STOP.exclude?(norm(x)) } == 2
      end
      out.join(" ")
    end

    def google
      answered = 0
      @seeds.each do |seed|
        list = google_suggestions(seed) or next
        answered += 1
        list.first(10).each_with_index do |term, i|
          entry = add(term) or next
          entry["google"] = [ entry["google"], i + 1 ].compact.min
          entry["hits"] += 1
        end
      end
      @warnings << "As sugestões de busca do Google não responderam agora." if answered.zero?
    end

    def google_suggestions(seed)
      Rails.cache.fetch("busca-google/#{norm(seed)}", expires_in: 1.day, skip_nil: true) do
        res = @http.get(GOOGLE, { client: "firefox", hl: "pt-BR", gl: "br", ie: "utf-8", oe: "utf-8", q: seed })
        next nil unless res.status == 200

        Array(JSON.parse(res.body.to_s.dup.force_encoding("UTF-8"))[1]).map(&:to_s)
      end
    rescue Faraday::Error, JSON::ParserError
      nil
    end

    def trends
      return @warnings << "Sem conta do Mercado Livre conectada: as buscas em alta da categoria ficaram de fora." unless @ml_client

      # o nome do tipo de produto (primeira palavra de cada busca: "pó", "secador") precisa aparecer no termo
      words = @seeds.map { |s| (norm(s).split - STOP).first }.compact.uniq
      lists = categories.filter_map { |chain| chain.lazy.filter_map { |id| trend_list(id) }.first }.uniq
      return @warnings << "O Mercado Livre não tem lista de buscas em alta para a categoria deste produto." if lists.empty?

      lists.each do |list|
        list.each_with_index do |term, i|
          next unless (norm(term).split & words).any?

          entry = add(term) or next
          entry["ml"] = [ entry["ml"], i + 1 ].compact.min
        end
      end
    rescue Ml::Client::Error
      @warnings << "As buscas em alta do Mercado Livre não responderam agora."
    end

    # categorias prováveis do produto (preditor do ML), cada uma com as de cima (da mais específica para a mais geral)
    def categories
      ids = @seeds.first(4).flat_map { |s| Array(@ml_client.domain_discovery(s, limit: 1)).map { |r| r["category_id"] } }.compact.uniq.first(3)
      ids.map { |id| Array(@ml_client.category(id)["path_from_root"]).map { |c| c["id"] }.reverse.first(3) }
    end

    def trend_list(category_id)
      Array(@ml_client.trends(category_id)).filter_map { |t| t["keyword"].presence }.presence
    rescue Ml::Client::NotFound
      nil
    end

    def add(term)
      text = term.to_s.squish.downcase
      return nil if text.size < 3 || text.size > 60

      entry = (@found[norm(text)] ||= { "term" => text, "google" => nil, "ml" => nil, "hits" => 0 })
      entry["term"] = text if accents(text) > accents(entry["term"]) # prefere a grafia com acento
      entry
    end

    def accents(text) = text.count("^ -~")

    # as listas vêm quase sem acento ("po facial"): cada palavra ganha a grafia com acento vista nas outras buscas
    def spell!
      best = (@seeds + @found.values.map { |t| t["term"] }).flat_map(&:split).select { |w| accents(w).positive? }
               .group_by { |w| norm(w) }.transform_values { |l| l.tally.max_by(&:last).first }
      @found.each_value { |t| t["term"] = t["term"].split.map { |w| accents(w).zero? ? best.fetch(w, w) : w }.join(" ") }
    end

    def score(t)
      google = t["google"] ? 11 - t["google"] + (t["hits"] - 1) * 3 : 0
      ml = t["ml"] ? 15 - (t["ml"] - 1) / 5 : 0
      [ google + ml + [ t["base"].to_i, 6 ].min, 1 ].max
    end

    def level(score) = score >= 12 ? "alta" : score >= 7 ? "media" : "baixa"
  end
end
