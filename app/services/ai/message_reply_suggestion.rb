# Seção Mensagens > "Sugerir resposta com IA" (21/12/2026, pedido do dono): a IA escreve a próxima mensagem ao comprador a
# partir de TODA a conversa daquela venda (inclusive o que a loja já mandou, sugerido pela IA ou escrito pelo usuário),
# dos dados da venda, do envio e do produto. Só sugere: o texto vai para o campo, o usuário revisa e envia.
module Ai
  class MessageReplySuggestion
    SYSTEM = <<~TXT.freeze
      Você escreve, em nome da loja, a próxima mensagem de pós-venda ao comprador no Mercado Livre Brasil. Regras:
      - Leia a conversa inteira e responda ao que ainda está pendente, sem repetir o que a loja já disse.
      - Use só o que a conversa, os dados da venda, do envio e do produto confirmam. Sem dado, não invente: diga que vai
        verificar e retornar.
      - Copie o tom, o cumprimento e a assinatura das mensagens que a loja já mandou (se houver).
      - Proibido pelo Mercado Livre: telefone, e-mail, links externos, redes sociais, pedir para comprar ou pagar fora do
        Mercado Livre, pedir avaliação positiva em troca de algo.
      - Seja cordial e direto, em português do Brasil, no máximo LIMITE caracteres (regra do Mercado Livre).
      Responda só com JSON: {"answer": "texto", "sources": ["de onde veio cada informação, curto"], "confidence": "alta|media|baixa"}
    TXT

    # messages: [{ who:, text:, date:, attachments: }] na ordem; order: dados da venda; product: dados do anúncio
    def self.call(company, messages:, order:, shipment:, product:, tone: [], limit: 350, http: nil)
      talk = messages.map do |m|
        files = Array(m[:attachments]).presence && " [anexos: #{Array(m[:attachments]).join(', ')}]"
        "#{m[:date].to_s.first(16)} #{m[:who]}: #{m[:text].to_s.squish}#{files}"
      end
      user = <<~TXT
        Conversa desta venda (da mais antiga para a mais nova):
        #{talk.join("\n").presence || '—'}

        Venda: #{order.presence || '—'}
        Envio: #{shipment.presence || '—'}
        Produto: #{product.presence || '—'}

        Outras mensagens que a loja já mandou (só para copiar o tom, o cumprimento e a assinatura):
        #{tone.join("\n").presence || '—'}
      TXT
      data = Ai::JsonChat.call(company, system: SYSTEM.sub("LIMITE", limit.to_s), user: user, http: http, max_tokens: 1200, feature: "mensagens")
      answer = data["answer"].to_s.strip
      raise Ai::JsonChat::Error, "A IA não devolveu uma resposta. Tente de novo." if answer.blank?

      { answer: answer, sources: Array(data["sources"]).map(&:to_s).first(5), confidence: data["confidence"].to_s.presence,
        too_long: answer.length > limit }
    end
  end
end
