# "Anunciar / Publicar" › "Sugerir títulos" (30/11/2026): um título por anúncio, escritos pela IA com a chave da
# plataforma (a mesma das fotos com IA) e registrados como chamada paga (CatalogImageGeneration, finalidade "titulo").
#
# Critérios (os mesmos do método de anúncios do dono, com palavras do Lunna):
#   - até o limite da categoria (no máximo 60 caracteres, contando espaços), conferido pelo código depois;
#   - produto + diferencial confirmado + benefício ou uso + palavra de busca;
#   - um diferente do outro na ordem das palavras e no foco (o ML inativa anúncios duplicados);
#   - só fatos do cadastro (marca, modelo, ficha técnica, descrição); nada inventado;
#   - sem marcas de concorrentes, sem erros de propósito, sem amontoar palavras, sem promessas de resultado;
#   - "profissional", "original" e "premium" só quando o cadastro sustenta;
#   - palavras de busca são hipóteses, salvo as buscas medidas pelo ML na categoria (quando há).
module Catalog
  module Publishing
    class Titles
      class Error < StandardError; end

      ROUNDS = 3

      PROMPT = <<~TXT.freeze
        Você escreve títulos de anúncios para o Mercado Livre Brasil. Escreva %<n>d título(s) NOVOS para o produto abaixo.

        Regras obrigatórias:
        1. Cada título com %<min>d a %<max>d caracteres, contando espaços. Nunca menos nem mais.
        2. Estrutura: o que é o produto + um diferencial confirmado + benefício ou uso + termo que o comprador digita na busca.
        3. Os títulos precisam ser diferentes entre si e dos títulos já usados: mude a ordem das palavras e o foco
           (um puxa pelo diferencial, outro pelo uso, outro pelo termo de busca). Nunca iguais nem quase iguais.
        4. Use só fatos que estão nos dados do produto (marca, modelo, ficha técnica, descrição). Não invente medida,
           material, quantidade, certificação ou resultado.
        5. Não cite marcas de outras empresas, não erre palavras de propósito, não repita a mesma palavra, não amontoe
           palavras-chave, não prometa resultado, ranking ou vendas.
        6. "Profissional", "original" e "premium" só se os dados disserem isso claramente.
        7. Sem preço, frete, promoção, "novo", estoque ou condição de venda; sem símbolos (! * / | - ,); sem tudo em maiúsculas.
        %<variation_rule>s

        Em "complementos", até 12 palavras ou expressões curtas confirmadas nos dados, que poderiam completar um título curto.
        Responda só JSON: {"titles":[{"title":"...","foco":"frase curta do foco"}],"complementos":["..."]}

        DADOS DO PRODUTO
        %<facts>s
      TXT

      def self.call(pub, user:, only_empty: true, http: nil) = new(pub, user, only_empty, http).call

      def initialize(pub, user, only_empty, http)
        @pub = pub
        @user = user
        @only_empty = only_empty
        @http = http
        @product = pub.catalog_product
        @ctx = Context.new(@product, pub)
      end

      # => { titles: { listing_key => "título" }, rejected: [...], warnings: [...], cost_usd: }
      # Até 17/12/2026 a resposta vinha cortada (o raciocínio do modelo gastava o limite de tamanho) e a tela dizia que a IA
      # não devolveu títulos. Agora: raciocínio desligado, motivo da recusa volta para a IA, título curto é completado pelo
      # código e, em último caso, entram os melhores que houver, com aviso. Só fica vazio se não houver nada aproveitável.
      def call
        begin
          Ai::TextQuota.check!(@pub.company) # limite de gerações de texto do plano (23/12/2026)
        rescue Ai::TextQuota::Exceeded => e
          raise Error, e.message
        end
        listings = @pub.listings
        # "Só os vazios" inclui os que passam do limite de caracteres da categoria (ex.: título replicado de outra conta)
        targets = @only_empty ? listings.select { |l| l["title"].to_s.strip.blank? || l["title"].to_s.squish.length > max_length } : listings
        return { titles: {}, rejected: [], warnings: [], cost_usd: 0 } if targets.empty?

        cfg = Catalog::Images::Config.new(@pub.company)
        router = Catalog::Images::OpenRouter.new(cfg.key, http: @http)
        keep = (listings - targets).map { |l| l["title"].to_s.squish }.compact_blank
        found = []
        rejected = []
        cost = 0.0
        ROUNDS.times do
          missing = targets.size - found.size
          break if missing <= 0

          data, c = router.json(cfg.text_model, prompt([ missing * 2, 4 ].max, keep + found, rejected), [], max_tokens: 3000, reasoning: false)
          cost += c.to_f
          log(cfg, c, Array(data["titles"]).any?)
          extras = Array(data["complementos"]).map { |x| x.to_s.squish }.compact_blank
          Array(data["titles"]).each do |t|
            break if found.size >= targets.size

            raw = rules.prepare(t.is_a?(Hash) ? t["title"] : t, [], min: min_length, max: max_length)
            same = reject_reason(raw, keep + found, short_ok: true) # igual a outro não vira novo só por ganhar uma palavra
            text = same ? raw : rules.prepare(raw, extras, min: min_length, max: max_length)
            reason = same || reject_reason(text, keep + found)
            reason ? rejected << { title: text, reason: reason } : found << text
          end
        end
        warnings = []
        if found.size < targets.size
          spare = spare_titles(rejected, keep + found).first(targets.size - found.size)
          warnings << "#{spare.size} título(s) ficaram fora da faixa de #{min_length} a #{max_length} caracteres: confira e complete antes de publicar." if spare.any?
          found.concat(spare)
        end
        raise Error, "A IA não respondeu com títulos agora. Tente de novo em instantes." if found.empty?

        warnings << "Faltaram #{targets.size - found.size} título(s): clique de novo para completar." if found.size < targets.size
        { titles: targets.first(found.size).map { |l| l["key"] }.zip(found).to_h, rejected: rejected, warnings: warnings, cost_usd: cost.round(6) }
      rescue Catalog::Images::Config::Error, Catalog::Images::OpenRouter::Error => e
        raise Error, e.message
      end

      def max_length = (@pub.data.dig("category", "max_title_length").presence || Checks::TITLE_MAX).to_i.clamp(20, Checks::TITLE_MAX)

      # mínimo 5 abaixo do limite (55 de 60), para aproveitar o campo que mais pesa na busca (18/12/2026)
      def min_length = max_length - (CatalogProduct::TITLE_MAX - CatalogProduct::TITLE_MIN)

      private

      # último caso: os do cadastro ainda não usados e os recusados só por serem curtos, do mais longo para o mais curto
      def spare_titles(rejected, taken)
        list = @product.unused_titles + rejected.map { |r| r[:title] }
        list.map { |t| t.to_s.squish }.select { |t| t.length.between?(20, max_length) && reject_reason(t, taken, short_ok: true).nil? }
            .uniq { |t| t.downcase }.sort_by { |t| -t.length }
      end

      def reject_reason(text, taken, short_ok: false)
        return "vazio" if text.blank?
        return "#{text.length} caracteres (máximo #{max_length})" if text.length > max_length
        return "#{text.length} caracteres (mínimo #{min_length})" if text.length < min_length && !short_ok

        norm = ->(s) { I18n.transliterate(s.downcase).gsub(/[^a-z0-9 ]/, " ").squish }
        return "igual a outro título" if taken.any? { |t| norm.(t) == norm.(text) }

        words = norm.(text).split
        return "palavra repetida" if words.select { |w| w.size > 3 }.tally.values.any? { |c| c > 1 }

        # o ML acrescenta a variação sozinho; fixar uma delas no título esconderia as outras
        return "cita o valor de uma variação" if rules.cites_variation?(text)

        nil
      end

      def rules = @rules ||= Catalog::TitleWriter.new(@product, nil, nil, nil, nil)

      def prompt(n, taken, refused = [])
        format(PROMPT, n: n, min: min_length, max: max_length, facts: facts(taken, refused),
                       variation_rule: if @ctx.variations?
                                         "   Nunca cite o valor de uma variação (#{@product.variation_axes.join(', ')}): o anúncio é um só e vende todas."
                                       else
                                         ""
                                       end)
      end

      def facts(taken, refused = [])
        p = @product
        lines = []
        lines << "Nome: #{p.name}"
        lines << "Marca: #{p.brand.presence || '—'} · Linha: #{p.line.presence || '—'} · Modelo: #{p.model.presence || '—'}"
        lines << "Categoria: #{@pub.data.dig('category', 'path').presence || p.category.presence || '—'}"
        lines << "Formato de venda: #{p.sale_format}" if p.sale_format != "unidade"
        lines << "Variações: #{@ctx.slots.map { |s| s[:name] }.compact.join(', ')}" if @ctx.variations?
        sheet = Array(@pub.data["technical_sheet"].presence || p.technical_sheet).map { |r| "#{r['name']}: #{r['value']}" }
        lines << "Ficha técnica: #{sheet.join('; ')}" if sheet.any?
        desc = (@pub.data["description"].presence || p.description).to_s.squish.first(2500)
        lines << "Descrição: #{desc}" if desc.present?
        if p.keywords.present?
          measured = p.keyword_research.to_h["terms"].present?
          lines << "#{measured ? 'Palavras-chave do produto, das buscas reais (use as primeiras)' : 'Palavras-chave do cadastro (hipóteses, não medidas)'}: #{p.keywords}"
        end
        lines << "Buscas medidas pelo Mercado Livre nesta categoria: #{trends.join(', ')}" if trends.any?
        lines << "Títulos já usados (não repetir): #{taken.join(' | ')}" if taken.any?
        lines << "Títulos recusados, corrija o motivo: #{refused.last(8).map { |r| "#{r[:title]} (#{r[:reason]})" }.join(' | ')}" if refused.any?
        lines.join("\n")
      end

      # buscas mais feitas na categoria (só leitura no ML); sem conta ou sem resposta, segue sem
      def trends
        @trends ||= begin
          cat = @pub.data.dig("category", "id")
          client = MlClientFor.call(@pub)
          cat && client ? Array(client.trends(cat)).first(15).filter_map { |t| t["keyword"] } : []
        rescue StandardError
          []
        end
      end

      def user_products?
        @pub.results[Publisher::MODEL_KEY].nil? || @pub.results[Publisher::MODEL_KEY] == "user_products"
      end

      def log(cfg, cost, ok)
        CatalogImageGeneration.create!(company: @pub.company, user: @user, catalog_product: @product, purpose: "titulo", model: cfg.text_model,
                                       key_source: cfg.key_source, status: ok ? "gerada" : "falhou", cost_usd: cost)
      end
    end
  end
end
