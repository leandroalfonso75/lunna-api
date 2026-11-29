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
        "conteudo" => { label: "O que vem na caixa", text: "todos os itens que aparecem nas fotos do produto organizados lado a lado sobre uma superfície clara, vistos de cima" }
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

      def prompt(product, scene, variation: nil, kit: false)
        facts = { "produto" => product.name, "marca" => product.brand, "categoria" => product.category }.compact_blank
        facts["variação"] = variation["attrs"].to_h.map { |k, v| "#{k} #{v}" }.join(", ") if variation
        <<~TXT
          Crie UMA fotografia publicitária quadrada (1:1), fotorrealista, para anúncio de marketplace.
          As fotos anexadas são o produto REAL#{facts.any? ? " (#{facts.map { |k, v| "#{k}: #{v}" }.join('; ')})" : ''}.#{kit ? KIT_NOTE : ''}
          O produto deve ficar IDÊNTICO ao das fotos: mesmo formato, mesmas cores e tonalidade, mesmos textos, rótulos e
          logotipos (letra por letra), mesmas peças e proporções. Não invente botões, peças, textos nem acessórios.
          Cena: #{SCENES.fetch(scene)[:text]}.
          Sem nenhum texto adicional, sem marcas d'água, sem bordas, sem preço. Produto nítido, ocupando boa parte da imagem.
        TXT
      end

      # produto de cor (base, batom, tinta...): a cor medida conta na conferência
      def color_product?(product) = product.variation_axes.any? { |a| a.to_s.match?(/\b(cor|cores|tom|tons|tonalidade)\b/i) }
    end
  end
end
