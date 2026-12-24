# Fidelidade ao produto real em toda imagem gerada por IA (24/12/2026, pedido do dono depois de um secador e um difusor
# redesenhados pela IA): a imagem é uma EDIÇÃO da foto real, não uma criação. O bloco vai no início e é repetido no fim
# do pedido ao modelo de imagem, em todas as funções que geram imagem (Criar Produto, anúncio existente, por variação).
module Catalog
  module Images
    module Fidelity
      module_function

      HEAD = <<~TXT.freeze
        REGRA Nº 1, ACIMA DE TODAS AS OUTRAS — PRODUTO IDÊNTICO À FOTO REAL.
        Trate esta tarefa como EDIÇÃO de foto, não como criação de produto. O produto das fotos de referência anexadas
        tem de aparecer EXATAMENTE como é: mesmo formato e proporções, mesmas cores e acabamentos (fosco, brilho,
        metálico), mesmos logotipos e textos impressos (letra por letra), mesmos botões, grades, saídas, bocais, furos,
        cabos e encaixes, mesmos acessórios e a mesma quantidade de peças.
        PROIBIDO: inventar, remover, redesenhar, "melhorar", modernizar ou trocar qualquer peça ou acessório; mudar a
        forma de uma peça; trocar a cor; criar um modelo parecido de outra marca.
        Só podem mudar: o fundo, o cenário, a luz e um ângulo de câmera plausível. Se não for possível manter o produto
        fiel numa cena, faça uma composição mais simples (fundo limpo, produto inteiro) em vez de mudar o produto.
      TXT

      TAIL = <<~TXT.freeze
        LEMBRE-SE (regra nº 1): o produto e cada acessório têm de ser cópias fiéis das fotos de referência. Qualquer
        diferença no produto torna a imagem inútil para o vendedor.
      TXT

      # legenda das referências: o modelo sabe que cada imagem anexada é uma foto real do mesmo produto
      def references_note(count)
        return "" if count.to_i <= 0

        "As #{count} imagens anexadas são fotos REAIS do mesmo produto (frente, lados, detalhes e acessórios). Use todas " \
          "para copiar o produto com precisão; cada acessório que aparece nelas é parte do produto e deve ser igual.\n"
      end

      # o motivo de uma reprovação anterior volta para o modelo na nova tentativa
      def retry_note(reason)
        return "" if reason.blank?

        "A TENTATIVA ANTERIOR FOI REPROVADA porque o produto ficou diferente da foto real: #{reason}. Corrija isso e " \
          "deixe o produto idêntico às referências.\n"
      end
    end
  end
end
