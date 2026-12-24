# Artes compostas pela IA de imagem (14/12/2026, 2ª rodada do dono: "inovar, nada de padrão de IA"). O diretor de arte
# decide o assunto e os textos (só com dados do produto); a IA de imagem compõe a peça inteira — foto e tipografia — com
# o texto EXATO, numa abordagem editorial escolhida por página. Proibido: cartões/caixas com ícone circular, selo pequeno
# em caixa-alta, título com uma palavra colorida. A conferência lê os textos da arte (têm de bater letra por letra) e o
# produto (fiel às fotos reais); reprovada duas vezes, a página volta ao molde desenhado pelo Lunna (art3).
module Catalog
  module Images
    module ArtAi
      APPROACHES = {
        "foto_inteira" => "fotografia publicitária ocupando a arte inteira (produto em uso ou em cena nova, nunca igual às fotos anexadas), " \
                          "com o texto sobreposto direto na foto numa área de respiro, em tipografia grande e limpa, sem caixas",
        "tipografia" => "composição tipográfica: o título enorme, em duas ou três linhas, ocupando metade da arte; o produto grande do " \
                        "outro lado, cortado pela borda, composição assimétrica; fundo liso na cor dominante do produto",
        "chamadas" => "produto grande no centro e chamadas curtas ligadas a partes do produto por linhas finas e retas (setas discretas), " \
                      "texto pequeno e elegante ao lado de cada ponta, sem nenhuma caixa ou ícone",
        "medidas" => "infográfico técnico de medidas: o produto com réguas finas e cotas (como desenho técnico) e os números grandes, " \
                     "fundo claro liso, estética de catálogo de design",
        "revista" => "página de revista: foto recortada em bloco grande à esquerda, coluna de texto à direita com título em fonte serifada " \
                     "grande e os itens em lista curta com travessões, muito espaço em branco"
      }.freeze
      FORBIDDEN = "PROIBIDO: cartões ou caixas brancas com ícone em círculo, selo pequeno em CAIXA-ALTA acima do título, palavra " \
                  "do título pintada de outra cor, emojis, molduras, preço, logotipos inventados, qualquer texto além do pedido."

      module_function

      # textos da página, na ordem em que devem aparecer
      def texts(page)
        list = [ page["title"], page["subtitle"] ]
        list += Array(page["items"]).flat_map { |i| [ i["title"], i["text"] ] }
        list += Array(page["callouts"]).flat_map { |c| [ c["title"], c["text"] ] }
        list += Array(page["numbers"]).flat_map { |n| [ n["value"], n["label"] ] }
        list += Array(page["tags"])
        list.map { |t| t.to_s.squish }.compact_blank.first(10)
      end

      def approach_for(page, index)
        case page["template"]
        when "measures" then "medidas"
        when "callouts", "zoom" then "chamadas"
        else %w[foto_inteira tipografia revista][index % 3]
        end
      end

      def prompt(product, page, approach, kit: false, note: nil, person: nil)
        lines = texts(page)
        Fidelity::HEAD + <<~TXT + Fidelity::TAIL
          Crie UMA arte quadrada (1:1) para anúncio de marketplace, com aparência de peça de agência de design editorial —
          nada de modelo pronto de apresentação. Produto: #{product.name}.#{kit ? " É um kit: mostre as peças nas quantidades das fotos." : ''}
          As fotos anexadas são só a referência do produto: ele tem de ficar IDÊNTICO (formato, cores, peças, quantidades),
          mas a cena, o fundo, a pessoa e a composição são NOVOS — nunca copie as fotos anexadas.
          Abordagem desta arte: #{APPROACHES.fetch(approach)}.
          #{person ? "Se a arte tiver pessoa, é esta (diferente das fotos anexadas e das outras imagens): #{person}." : ''}
          Escreva EXATAMENTE estes textos, em português, sem mudar nenhuma letra, sem acrescentar nada (um por linha, o
          primeiro é o título):
          #{lines.map { |l| "- #{l}" }.join("\n")}
          Tipografia: no máximo duas famílias, hierarquia clara, tudo legível no celular; cores tiradas do próprio produto.
          #{FORBIDDEN}
          #{note.present? ? "Pedido do vendedor para esta arte: #{note}" : ''}
        TXT
      end

      CHECK = <<~TXT.freeze
        Você confere uma arte de anúncio. Abaixo está a lista dos textos que ela deve ter. Transcreva letra por letra todos os
        textos visíveis na arte e compare. Responda só JSON:
        {"textos_arte":[],"faltando":[],"com_erro":[],"texto_extra":[],"ok":true,"motivo":"frase curta"}
        "ok" é true só se todos os textos pedidos aparecem sem erro de letra e não há texto inventado.
        Textos pedidos:
      TXT

      # => [ok, check, cost]
      def check_texts(router, model, bytes, mime, expected)
        url = "data:#{mime};base64,#{Base64.strict_encode64(bytes)}"
        data, cost = router.json(model, CHECK + expected.map { |e| "- #{e}" }.join("\n"), [ url ])
        ok = data["ok"] == true && Array(data["faltando"]).empty? && Array(data["com_erro"]).empty?
        [ ok, data.slice("faltando", "com_erro", "texto_extra", "motivo"), cost ]
      end
    end
  end
end
