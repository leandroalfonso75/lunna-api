# Anexo que a tela manda (data URL em base64 + nome) para subir ao Mercado Livre: mensagens de pós-venda (21/12/2026)
# e respostas de reclamação (29/12/2026). Regra do ML para reclamações (doc "Attach files to the message"): JPG, PNG ou
# PDF, até 5 MB, nome com até 125 caracteres (letras, números, ponto, hífen, sublinhado).
module Ml
  module AttachmentData
    TYPES = { "image/jpeg" => "jpg", "image/png" => "png", "application/pdf" => "pdf" }.freeze
    MAX_BYTES = 5.megabytes
    MAX_FILES = 5

    Parsed = Struct.new(:bytes, :name, :mime, :error, keyword_init: true)

    # => Parsed com bytes/name/mime, ou com error (mensagem para a tela)
    # spaces: false troca espaços por "_" (as reclamações não aceitam espaço no nome).
    def self.parse(data, name, spaces: true)
      m = data.to_s.match(%r{\Adata:([\w/+.-]+);base64,(.+)\z}m)
      ext = m && TYPES[m[1]]
      return Parsed.new(error: "Tipo de arquivo não aceito. Envie JPG, PNG ou PDF.") unless ext

      bytes = Base64.decode64(m[2])
      return Parsed.new(error: "Arquivo maior que 5 MB.") if bytes.bytesize > MAX_BYTES

      name = clean_name(name, ext)
      Parsed.new(bytes: bytes, name: spaces ? name : name.tr(" ", "_"), mime: m[1])
    end

    def self.clean_name(name, ext)
      clean = name.to_s.strip.gsub(/[^\w.\- ]/, "_").first(80).presence || "anexo.#{ext}"
      clean.downcase.end_with?(".#{ext}", (ext == "jpg" ? ".jpeg" : ".#{ext}")) ? clean : "#{clean}.#{ext}"
    end

    # Recusa do ML ao subir o anexo, em português
    def self.ml_reason(error)
      case error.message
      when /invalid_extension|extension/i then "o tipo do arquivo não é aceito"
      when /invalid_size|size|too large/i then "o arquivo é grande demais"
      else error.message.to_s.split(" — ", 2).last.to_s.first(200)
      end
    end
  end
end
