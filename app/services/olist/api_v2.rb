# API v2 do Olist (antigo Tiny), com o token gerado pela empresa no Olist. Usada só no que a API v3 não faz (criar a nota
# fiscal de devolução, 22/12/2026). `check` só consulta os dados da conta (info.php): serve para validar o token.
module Olist
  class ApiV2
    BASE_URL = "https://api.tiny.com.br/api2/".freeze

    def initialize(token)
      @token = token.to_s.strip
    end

    # => { ok: true, account: "Razão social" } ou { ok: false, error: "token invalido" }
    def check
      body = post("info.php")
      retorno = body["retorno"].to_h
      return { ok: false, error: Array(retorno["erros"]).filter_map { |e| e["erro"] }.join("; ").presence || "resposta inesperada" } unless retorno["status"] == "OK"

      conta = retorno["conta"].to_h
      { ok: true, account: conta["razao_social"].presence || conta["fantasia"].presence || conta["nome"].presence }
    rescue Faraday::Error, JSON::ParserError => e
      { ok: false, error: "Olist não respondeu (#{e.class.name.demodulize})" }
    end

    private

    def post(path, params = {})
      response = http.post(path, params.merge(token: @token, formato: "json"))
      JSON.parse(response.body.to_s)
    end

    def http
      @http ||= Faraday.new(url: BASE_URL, request: { timeout: 30, open_timeout: 10 }) { |f| f.request :url_encoded }
    end
  end
end
