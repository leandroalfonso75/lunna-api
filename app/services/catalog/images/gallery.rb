# Sequência da galeria do "Criar Produto com IA" (29/11/2026; regras do projeto, docs/secoes/produtos-ia.md):
#   1. capa: foto real recortada em fundo branco puro, sem texto (regra dos marketplaces);
#   2. outros ângulos em fundo branco: as demais fotos reais recortadas (até 2);
#   3–6. cenas geradas pela IA a partir da foto real: em uso, detalhe, ambiente e o que vem na caixa.
# Só dados confirmados: o pedido à IA usa apenas o nome, a marca e a categoria da ficha (o que o usuário digitou ou
# confirmou) e nunca escreve textos, medidas ou benefícios na imagem; o produto tem de ficar idêntico à foto real.
module Catalog
  module Images
    module Gallery
      SCENES = {
        "uso" => { label: "Em uso", text: "o produto sendo usado por uma pessoa, de forma natural, num ambiente real que combine com quem compra este produto" },
        "detalhe" => { label: "Detalhe", text: "close aproximado do produto mostrando acabamento, textura e qualidade, fundo neutro desfocado" },
        "ambiente" => { label: "Ambiente", text: "o produto em destaque num ambiente bonito do dia a dia, luz natural suave, sem pessoas" },
        "conteudo" => { label: "O que vem na caixa", text: "todos os itens que aparecem nas fotos do produto organizados lado a lado sobre uma superfície clara, vistos de cima" },
        # capa inédita (14/12/2026): opcional; o padrão continua a capa recortada da foto real (sem custo)
        "capa_ia" => { label: "Capa gerada pela IA (fundo branco)", text: "o produto SOZINHO sobre fundo branco puro (#FFFFFF), em estúdio, sem pessoas, sem cenário, sem objetos extras, sem sombras fortes, ocupando cerca de 85% da imagem; ângulo diferente das fotos anexadas" }
      }.freeze
      DEFAULT_SCENES = %w[uso detalhe ambiente].freeze
      KIT_NOTE = " É um KIT: a primeira foto é a montagem com todos os itens do kit, nas quantidades certas; as outras " \
                 "são cada item. Mostre TODOS os itens juntos, nas quantidades da montagem, com tamanhos proporcionais entre " \
                 "si; não junte nem invente itens."
      MAX_WHITE_EXTRA = 2

      module_function

      def label(scene)
        return "Capa (fundo branco)" if scene == "capa"
        return "Fundo branco" if scene == "branco"
        return "Arte · #{ArtText::ARTS.dig(scene.delete_prefix('arte_'), :label)}" if scene.to_s.start_with?("arte_")

        SCENES.dig(scene, :label) || scene
      end

      # Variedade (14/12/2026, pedido do dono): as fotos anexadas são só a referência do PRODUTO; cada cena sorteia um
      # ângulo, uma luz e uma composição diferentes e recebe o que evitar (a proposta de uma imagem reprovada).
      ANGLES = [ "vista de cima (flat lay)", "ângulo de 45 graus", "à altura dos olhos", "close lateral com profundidade de campo",
                 "plano aberto com bastante respiro", "ângulo baixo, levemente de baixo para cima" ].freeze
      LIGHTS = [ "luz natural de janela, suave", "luz de fim de tarde, quente", "luz de estúdio difusa e limpa", "luz lateral marcada, com sombras suaves",
                 "luz clara e fria de manhã" ].freeze
      COMPOSITIONS = [ "produto descentralizado pela regra dos terços", "produto centralizado com elementos ao redor", "diagonal dinâmica",
                       "primeiro plano nítido e fundo desfocado", "composição minimalista com poucos elementos" ].freeze

      def variety(seed = nil)
        rng = seed ? Random.new(seed) : Random.new
        { angle: ANGLES.sample(random: rng), light: LIGHTS.sample(random: rng), composition: COMPOSITIONS.sample(random: rng) }
      end

      def prompt(product, scene, variation: nil, kit: false, avoid: nil, seed: nil)
        facts = { "produto" => product.name, "marca" => product.brand, "categoria" => product.category }.compact_blank
        facts["variação"] = variation["attrs"].to_h.map { |k, v| "#{k} #{v}" }.join(", ") if variation
        v = variety(seed)
        <<~TXT
          Crie UMA fotografia publicitária quadrada (1:1), fotorrealista, INÉDITA, para anúncio de marketplace.
          As fotos anexadas são só a referência do produto REAL#{facts.any? ? " (#{facts.map { |k, val| "#{k}: #{val}" }.join('; ')})" : ''}.#{kit ? KIT_NOTE : ''}
          O produto deve ficar IDÊNTICO ao das fotos: mesmo formato, mesmas cores e tonalidade, mesmos textos, rótulos e
          logotipos (letra por letra), mesmas peças, quantidades e proporções. Não invente botões, peças, textos nem acessórios.
          NÃO copie das fotos anexadas o cenário, o fundo, a pessoa, o cabelo/penteado, a pose, o enquadramento nem a
          composição: crie uma cena nova, diferente de todas as fotos anexadas.
          Cena: #{SCENES.fetch(scene)[:text]}.
          #{scene == 'capa_ia' ? "Direção desta imagem: #{v[:angle]}." : "Direção desta imagem: #{v[:angle]}; #{v[:light]}; #{v[:composition]}."}
          #{avoid.present? ? "EVITE a proposta desta imagem reprovada (faça algo claramente diferente em cenário, ângulo e composição): #{avoid}" : ''}
          Sem nenhum texto adicional, sem marcas d'água, sem bordas, sem preço. Produto nítido, ocupando boa parte da imagem.
        TXT
      end

      # produto de cor (base, batom, tinta...): a cor medida conta na conferência
      def color_product?(product) = product.variation_axes.any? { |a| a.to_s.match?(/\b(cor|cores|tom|tons|tonalidade)\b/i) }
    end
  end
end
