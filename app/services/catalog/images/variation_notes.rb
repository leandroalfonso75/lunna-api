# Sugere a orientação de cada variação para as imagens próprias (18/12/2026): a IA olha a foto real e o nome da variação
# e diz o que muda nela (ex.: em tom de maquiagem, a pele da modelo compatível). O usuário confere e edita antes de gerar.
module Catalog
  module Images
    class VariationNotes
      BATCH = 10

      PROMPT = <<~TXT.freeze
        Você prepara as instruções de um fotógrafo para as imagens de CADA variação de um produto de marketplace.
        Produto: %<product>s
        Variações (cada imagem anexada é a foto real da variação indicada):
        %<list>s

        Para cada variação escreva UMA frase curta em português (até 160 caracteres) com o que deve mudar nas imagens dela:
        - produto com tom para a pele (base, pó, corretivo, contorno): descreva a pessoa adulta cuja pele combina com a cor
          do produto na foto — profundidade da pele (muito clara, clara, média, morena, escura, retinta) e subtom (rosado,
          neutro, amarelado, oliva), sem falar do cabelo. Use a cor que você VÊ na foto, o nome sozinho engana;
        - cor de cabelo: a pessoa com o cabelo no resultado dessa cor;
        - outros produtos (roupa, acessório, utensílio): cenário e cores que valorizam essa cor ou esse modelo, sem exagero.
        Não invente características do produto, não cite medidas nem benefícios, não descreva crianças nem pessoas famosas.
        Sem nada que mude entre as variações, devolva texto vazio.
        Responda só JSON: {"variacoes":[{"n":1,"texto":"..."}]}
      TXT

      def initialize(product, user:, config: nil, router: nil, tools: Tools)
        @product = product
        @user = user
        @config = config || Config.new(product.company)
        @router = router
        @tools = tools
      end

      # => { chave => texto }
      def call(keys)
        vars = @product.variations.select { |v| keys.include?(v["key"]) }.first(BATCH)
        return {} if vars.empty?

        photos = []
        list = vars.each_with_index.map do |v, i|
          ref = @product.assets.where(kind: "referencia", variation_key: v["key"]).order(:position, :id).first
          photos << "data:image/jpeg;base64,#{Base64.strict_encode64(@tools.thumb(ref.data, 512))}" if ref
          "#{i + 1}. #{v['attrs'].to_h.map { |k, val| "#{k} #{val}" }.join(', ')} — #{ref ? "imagem #{photos.size}" : 'sem foto'}"
        end
        prompt = format(PROMPT, product: [ @product.name, @product.category ].compact_blank.join(" · "), list: list.join("\n"))
        data, cost = router.json(@config.check_model, prompt, photos, reasoning: false)
        CatalogImageGeneration.create!(company: @product.company, user: @user, catalog_product: @product, purpose: "texto", scene: "orientacoes",
                                       model: @config.check_model, key_source: @config.key_source, status: "conferida", attempt: 1, cost_usd: cost)
        Array(data["variacoes"]).each_with_object({}) do |r, out|
          v = r.is_a?(Hash) && r["n"].to_i.positive? && vars[r["n"].to_i - 1] or next
          text = r["texto"].to_s.squish.first(VariationPlan::NOTE_MAX)
          out[v["key"]] = text if text.present?
        end
      end

      private

      def router = @router ||= OpenRouter.new(@config.key)
    end
  end
end
