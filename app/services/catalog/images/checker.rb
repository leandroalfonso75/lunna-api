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
        cada imagem. Passo 2: liste as peças/itens do produto em cada imagem. Passo 3: compare formato, cor/tonalidade e
        acabamento (diferença leve causada só pela luz da cena é aceitável). Seja rigoroso: letra trocada, logotipo diferente,
        peça faltando ou a mais, ou tom diferente reprova. Responda só JSON:
        {"textos_real":[],"textos_gerada":[],"pecas_real":[],"pecas_gerada":[],"textos_iguais":true,"pecas_iguais":true,
         "formato_igual":true,"cor_igual":true,"aprovada":true,"motivo":"frase curta em português"}
      TXT

      Result = Struct.new(:approved, :check, :cost, keyword_init: true)

      def initialize(router, model, tools: Tools)
        @router = router
        @model = model
        @tools = tools
      end

      def call(ref_asset, gen_bytes, gen_mime, color: false)
        urls = [ ref_asset.data_url, "data:#{gen_mime};base64,#{Base64.strict_encode64(gen_bytes)}" ]
        data, cost = @router.json(@model, PROMPT, urls)
        if data.blank? # resposta sem JSON: pergunta de novo uma vez (antes de reprovar por falta de resposta)
          data, cost2 = @router.json(@model, PROMPT, urls)
          cost = cost.to_f + cost2.to_f
        end
        check = data.slice("textos_real", "textos_gerada", "pecas_real", "pecas_gerada", "textos_iguais", "pecas_iguais",
                           "formato_igual", "cor_igual", "motivo").merge("modelo" => @model)
        approved = data["aprovada"] == true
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
