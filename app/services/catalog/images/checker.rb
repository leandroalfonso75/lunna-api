# Conferência de fidelidade de cada foto gerada (29/11/2026): um modelo mais forte compara o produto da foto gerada
# com o da foto real (transcreve os textos letra por letra, lista as peças, compara formato e cor) e, em produto de
# cor, mede a diferença de cor do produto recortado nas duas fotos (Delta E). Reprova na dúvida.
module Catalog
  module Images
    class Checker
      COLOR_LIMIT = 18.0 # Delta E médio do produto recortado; a luz da cena muda um pouco a cor, troca de tom muda muito

      PROMPT = <<~TXT.freeze
        Você confere fotos de produto para anúncio. Imagem 1 = foto REAL do produto. Imagem 2 = foto GERADA por IA que deveria
        mostrar o MESMO produto. Ignore o cenário. Passo 1: transcreva letra por letra todos os textos visíveis no produto em
        cada imagem. Passo 2: liste as peças/itens do produto em cada imagem. Passo 3: compare, peça por peça: formato e
        contorno de cada peça; proporção entre as peças; cor/tonalidade e acabamento (fosco, brilho, metálico); logotipos e
        textos; número, formato e posição de botões, saídas, grades, furos, bocais, pinos, cabos e encaixes; acessórios
        (quantidade e formato de cada um). Diferença leve causada só pela luz da cena é aceitável. Seja rigoroso: qualquer
        peça redesenhada, de outro formato, faltando ou a mais, letra trocada, logotipo diferente ou tom diferente REPROVA
        (o produto não pode ser "parecido": tem de ser o mesmo). Liste em "diferencas" só as diferenças do PRODUTO (nunca do cenário, do fundo ou da luz); sem diferença, lista vazia. Passo 4 (14/12/2026): a foto gerada tem de ser uma CENA NOVA —
        marque "copia_da_referencia" só quando ela parecer a MESMA foto real com pequenas mudanças (mesmo cenário/fundo E
        mesma pessoa, penteado ou arrumação dos itens); outro ambiente, outra pessoa ou outra arrumação, mesmo com pose ou
        ângulo parecidos, NÃO é cópia. Cópia reprova mesmo com o produto certo. Responda só JSON:
        {"textos_real":[],"textos_gerada":[],"pecas_real":[],"pecas_gerada":[],"diferencas":[],"textos_iguais":true,"pecas_iguais":true,
         "formato_igual":true,"cor_igual":true,"copia_da_referencia":false,"aprovada":true,"motivo":"frase curta em português"}
      TXT

      Result = Struct.new(:approved, :check, :cost, keyword_init: true)

      def initialize(router, model, tools: Tools)
        @router = router
        @model = model
        @tools = tools
      end

      # extra_refs (24/12/2026): outras fotos reais do mesmo produto (lados, detalhes, acessórios), para a comparação
      # peça por peça; vão antes da gerada, que é sempre a última imagem.
      def call(ref_asset, gen_bytes, gen_mime, color: false, request: nil, extra_refs: [], check_copy: true)
        prompt = PROMPT
        extra = Array(extra_refs).compact_blank
        if extra.any?
          n = extra.size + 1
          prompt = prompt.sub("Imagem 1 = foto REAL do produto. Imagem 2 = foto GERADA por IA",
                              "Imagens 1 a #{n} = fotos REAIS do mesmo produto (use todas, inclusive as dos acessórios). Imagem #{n + 1} (a última) = foto GERADA por IA")
        end
        # pedido da variação (18/12/2026), ex.: tom de pele da modelo
        prompt += "Passo 5: o vendedor pediu para esta variação: \"#{request}\". Inclua no JSON \"pedido_atendido\": false só se a foto gerada contrariar claramente esse pedido (ex.: pele da pessoa de outro tom); senão true.\n" if request
        urls = [ ref_asset.data_url, *extra, "data:#{gen_mime};base64,#{Base64.strict_encode64(gen_bytes)}" ]
        data, cost = @router.json(@model, prompt, urls)
        if data.blank? # resposta sem JSON: pergunta de novo uma vez (antes de reprovar por falta de resposta)
          data, cost2 = @router.json(@model, prompt, urls)
          cost = cost.to_f + cost2.to_f
        end
        check = data.slice("textos_real", "textos_gerada", "pecas_real", "pecas_gerada", "diferencas", "textos_iguais", "pecas_iguais",
                           "formato_igual", "cor_igual", "copia_da_referencia", "motivo").merge("modelo" => @model)
        approved = data["aprovada"] == true
        if request && data["pedido_atendido"] == false
          approved = false
          check["pedido_atendido"] = false
          check["motivo"] = [ check["motivo"], "não seguiu a orientação da variação" ].compact_blank.join("; ")
        end
        # qualquer item objetivo diferente reprova, mesmo que o modelo tenha marcado "aprovada"
        if approved && (%w[textos_iguais pecas_iguais formato_igual cor_igual].any? { |k| data[k] == false } || Array(data["diferencas"]).any?)
          approved = false
          check["motivo"] = [ check["motivo"], Array(data["diferencas"]).first(3).join("; ").presence || "o produto ficou diferente da foto real" ].compact_blank.join("; ")
        end
        if check_copy && data["copia_da_referencia"] == true && approved
          approved = false
          check["motivo"] = [ check["motivo"], "a cena ficou quase igual à foto de referência" ].compact_blank.join("; ")
        end
        if color
          delta = begin
            @tools.color(ref_asset.data, gen_bytes)["delta_e"]
          rescue Tools::Error
            nil
          end
          check["delta_e"] = delta
          if delta && delta > COLOR_LIMIT
            approved = false
            check["motivo"] = [ check["motivo"], "cor medida diferente da foto real (diferença #{delta})" ].compact_blank.join("; ")
          end
        end
        check["motivo"] = "a conferência não respondeu de forma clara" if data.blank?
        check["aprovada"] = approved
        Result.new(approved: approved, check: check, cost: cost)
      end
    end
  end
end
