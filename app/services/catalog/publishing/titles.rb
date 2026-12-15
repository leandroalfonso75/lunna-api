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

      PROMPT = <<~TXT.freeze
        Você escreve títulos de anúncios para o Mercado Livre Brasil. Escreva %<n>d título(s) NOVOS para o produto abaixo.

        Regras obrigatórias:
        1. Cada título com no máximo %<max>d caracteres, contando espaços. Aproveite o espaço sem passar do limite.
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

        Responda só JSON: {"titles":[{"title":"...","foco":"frase curta do foco"}]}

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

      # => { titles: { listing_key => "título" }, rejected: [...], cost_usd: }
      def call
        listings = @pub.listings
        # "Só os vazios" inclui os que passam do limite de caracteres da categoria (ex.: título replicado de outra conta)
        targets = @only_empty ? listings.select { |l| l["title"].to_s.strip.blank? || l["title"].to_s.squish.length > max_length } : listings
        return { titles: {}, rejected: [], cost_usd: 0 } if targets.empty?

        cfg = Catalog::Images::Config.new(@pub.company)
        router = Catalog::Images::OpenRouter.new(cfg.key, http: @http)
        keep = (listings - targets).map { |l| l["title"].to_s.squish }.compact_blank
        found = []
        rejected = []
        cost = 0.0
        2.times do # o que sair fora das regras (tamanho, repetido) é pedido de novo uma vez
          missing = targets.size - found.size
          break if missing <= 0

          data, c = router.json(cfg.text_model, prompt(missing, keep + found), [], max_tokens: 1500)
          cost += c.to_f
          log(cfg, c, data.present?)
          Array(data["titles"]).each do |t|
            text = (t.is_a?(Hash) ? t["title"] : t).to_s.squish.delete_suffix(".")
            reason = reject_reason(text, keep + found)
            reason ? rejected << { title: text, reason: reason } : found << text
          end
        end
        raise Error, "A IA não devolveu títulos dentro das regras. Tente de novo." if found.empty?

        { titles: targets.first(found.size).map { |l| l["key"] }.zip(found).to_h, rejected: rejected, cost_usd: cost.round(6) }
      rescue Catalog::Images::Config::Error, Catalog::Images::OpenRouter::Error => e
        raise Error, e.message
      end

      def max_length = (@pub.data.dig("category", "max_title_length").presence || Checks::TITLE_MAX).to_i.clamp(20, Checks::TITLE_MAX)

      private

      def reject_reason(text, taken)
        return "vazio" if text.blank?
        return "#{text.length} caracteres (máximo #{max_length})" if text.length > max_length

        norm = ->(s) { I18n.transliterate(s.downcase).gsub(/[^a-z0-9 ]/, " ").squish }
        return "igual a outro título" if taken.any? { |t| norm.(t) == norm.(text) }

        words = norm.(text).split
        return "palavra repetida" if words.select { |w| w.size > 3 }.tally.values.any? { |c| c > 1 }

        nil
      end

      def prompt(n, taken)
        format(PROMPT, n: n, max: max_length, facts: facts(taken),
                       variation_rule: if @ctx.variations? && user_products?
                                         "   Não ponha no título o valor das variações (#{@product.variation_axes.join(', ')}): o Mercado Livre acrescenta sozinho."
                                       else
                                         ""
                                       end)
      end

      def facts(taken)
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
        lines << "Palavras-chave do cadastro (hipóteses, não medidas): #{p.keywords}" if p.keywords.present?
        lines << "Buscas medidas pelo Mercado Livre nesta categoria: #{trends.join(', ')}" if trends.any?
        lines << "Títulos já usados (não repetir): #{taken.join(' | ')}" if taken.any?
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
