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
        # capa e fundo branco gerados pela IA (14/12/2026, padrão desde a 2ª rodada do dono): produto sozinho, inédito; o
        # recorte da foto real virou opção desmarcada
        "capa_ia" => { label: "Capa gerada pela IA (fundo branco)", text: "o produto SOZINHO sobre fundo branco puro (#FFFFFF), em estúdio, sem pessoas, sem cabelo, sem cenário, sem objetos extras, sem sombras fortes, ocupando cerca de 85% da imagem; arrumação e ângulo diferentes das fotos anexadas" },
        "branco_ia" => { label: "Fundo branco pela IA (arranjo)", text: "o produto SOZINHO sobre fundo branco puro (#FFFFFF), sem pessoas e sem cabelo, numa arrumação nova: se for kit ou tiver várias peças, espalhadas em leque ou em grade organizada mostrando a variedade; se for peça única, em três quartos com leve sombra de contato" },
        "branco_ia_2" => { label: "Fundo branco pela IA (detalhe)", text: "close de estúdio sobre fundo branco puro (#FFFFFF), sem pessoas e sem cabelo, de 2 ou 3 peças do produto (ou de uma parte da peça única) mostrando acabamento, textura, fecho e material, com profundidade de campo rasa" },
        # só nas imagens próprias por variação (18/12/2026)
        "modelo" => { label: "Modelo com o resultado", variation: true, text: "retrato aproximado de uma pessoa adulta que combina com esta variação, com o produto já aplicado ou em uso e o resultado natural e visível, e o produto em destaque ao lado dela" },
        "amostra" => { label: "Amostra da cor e textura", variation: true, text: "o produto ao lado de uma amostra real da cor e da textura DESTA variação (o próprio produto espalhado ou um detalhe do material), em close, sobre fundo claro e limpo" },
        "mao" => { label: "Produto na mão", variation: true, text: "o produto desta variação seguro por uma mão adulta, em close, com fundo claro desfocado, mostrando o tamanho e a cor reais" }
      }.freeze
      PERSON_SCENES = %w[uso modelo mao].freeze
      WHITE_SCENES = %w[capa_ia branco_ia branco_ia_2].freeze
      DEFAULT_SCENES = %w[capa_ia branco_ia branco_ia_2 uso detalhe ambiente].freeze
      MAX_GALLERY = 10 # limite de fotos por anúncio no Mercado Livre
      KIT_NOTE = " É um KIT: a primeira foto é a montagem com todos os itens do kit, nas quantidades certas; as outras " \
                 "são cada item. Mostre TODOS os itens juntos, nas quantidades da montagem, com tamanhos proporcionais entre " \
                 "si; não junte nem invente itens."
      MAX_WHITE_EXTRA = 2

      module_function

      # cena repetida na mesma galeria: "modelo~2" é a 2ª imagem do tipo "modelo"
      def base(scene) = scene.to_s.split("~").first.to_s

      def label(scene)
        scene, n = scene.to_s.split("~")
        return "#{label(scene)} (#{n})" if n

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

      # Pessoas diferentes em cada imagem da galeria (14/12/2026, pedido do dono: "sempre mudar o modelo/avatar")
      PEOPLE = [ "mulher de uns 20 anos, pele negra, cabelo crespo volumoso", "mulher de uns 30 anos, pele clara, cabelo liso castanho curto",
                 "adolescente de uns 15 anos, pele morena, cabelo ondulado longo", "mulher de uns 40 anos, descendente de asiáticos, cabelo liso preto na altura dos ombros",
                 "mulher de uns 25 anos, ruiva, cabelo cacheado", "menina de uns 8 anos, pele parda, cabelo trançado",
                 "mulher de uns 35 anos, pele morena clara, cabelo loiro ondulado", "mulher de uns 50 anos, pele negra, cabelo grisalho curto" ].freeze

      # adultos sem tom de pele definido: nas imagens próprias a pele vem da orientação da variação
      ADULTS = [ "mulher de uns 25 anos, cabelo cacheado solto", "mulher de uns 30 anos, cabelo liso na altura dos ombros", "mulher de uns 40 anos, cabelo curto",
                 "mulher de uns 35 anos, cabelo preso em coque", "mulher de uns 50 anos, cabelo ondulado", "mulher de uns 28 anos, cabelo longo com ondas" ].freeze

      # o modelo de imagem não entende sozinho a profundidade da pele em português ("retinta" saía morena, 18/12/2026)
      SKIN = { /retint|muito escur/i => "pele negra muito escura, marrom profundo quase preto (very deep dark skin, Fitzpatrick VI)",
               /pele (negra|escura)/i => "pele negra escura (dark brown skin, Fitzpatrick V)",
               /muito clar/i => "pele muito clara (very fair skin, Fitzpatrick I)" }.freeze

      # a orientação da variação vem primeiro: é ela que define a pele; o resto (idade, cabelo) só varia a pessoa
      def person_for(note, person)
        skin = SKIN.find { |re, _| note.match?(re) }&.last
        "#{[ note, skin ].compact.join(' — ')}. A pele do rosto, do corpo e das mãos tem de ser claramente assim. Idade e cabelo (sem mudar a pele): #{person}"
      end

      # pessoa ainda não usada nesta galeria (used: as descrições já usadas)
      def person(used = [], from: PEOPLE)
        ((from - Array(used)).presence || from).sample
      end

      def variety(seed = nil)
        rng = seed ? Random.new(seed) : Random.new
        { angle: ANGLES.sample(random: rng), light: LIGHTS.sample(random: rng), composition: COMPOSITIONS.sample(random: rng) }
      end

      def prompt(product, scene, variation: nil, kit: false, avoid: nil, seed: nil, person: nil, note: nil, common: false)
        scene, repeated = scene.to_s.split("~")
        facts = { "produto" => product.name, "marca" => product.brand, "categoria" => product.category }.compact_blank
        facts["variação"] = variation["attrs"].to_h.map { |k, v| "#{k} #{v}" }.join(", ") if variation
        v = variety(seed)
        Fidelity::HEAD + <<~TXT + Fidelity::TAIL
          Crie UMA fotografia publicitária quadrada (1:1), fotorrealista, para anúncio de marketplace, com cena nova.
          As fotos anexadas são só a referência do produto REAL#{facts.any? ? " (#{facts.map { |k, val| "#{k}: #{val}" }.join('; ')})" : ''}.#{kit ? KIT_NOTE : ''}
          O produto deve ficar IDÊNTICO ao das fotos: mesmo formato, mesmas cores e tonalidade, mesmos textos, rótulos e
          logotipos (letra por letra), mesmas peças, quantidades e proporções. Não invente botões, peças, textos nem acessórios.
          NÃO copie das fotos anexadas o cenário, o fundo, a pessoa, o cabelo/penteado, a pose, o enquadramento nem a
          composição: crie uma cena nova, diferente de todas as fotos anexadas.
          Cena: #{SCENES.fetch(scene)[:text]}.
          #{WHITE_SCENES.include?(scene) ? "Direção desta imagem: #{v[:angle]}." : "Direção desta imagem: #{v[:angle]}; #{v[:light]}; #{v[:composition]}."}
          #{repeated ? "É a #{repeated}ª imagem deste tipo na galeria: enquadramento e proposta claramente diferentes das outras." : ''}
          #{note.present? ? "Orientação desta variação (siga à risca, sem mudar o produto): #{note}" : ''}
          #{common ? 'Esta imagem será usada em TODAS as variações do produto: mostre o que elas têm em comum, sem destacar a cor ou o tom.' : ''}
          #{PERSON_SCENES.include?(scene) ? "Se aparecer pessoa, use OUTRA pessoa (outro rosto, outra cor e outro corte de cabelo, outra roupa) e outro ambiente que os das fotos anexadas#{person ? "; nesta imagem, a pessoa é: #{person}" : ''}." : ''}
          #{avoid.present? ? "EVITE a proposta desta imagem reprovada (faça algo claramente diferente em cenário, ângulo e composição): #{avoid}" : ''}
          Sem nenhum texto adicional, sem marcas d'água, sem bordas, sem preço. Produto nítido, ocupando boa parte da imagem.
        TXT
      end

      # produto de cor (base, batom, tinta...): a cor medida conta na conferência
      def color_product?(product) = product.variation_axes.any? { |a| a.to_s.match?(/\b(cor|cores|tom|tons|tonalidade)\b/i) }
    end
  end
end
