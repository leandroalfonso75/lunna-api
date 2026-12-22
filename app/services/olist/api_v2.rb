# API v2 do Olist (antigo Tiny), com o token gerado pela empresa no Olist. Usada só no que a API v3 não faz (criar a nota
# fiscal de devolução, 22/12/2026). `check` só consulta os dados da conta (info.php): serve para validar o token.
module Olist
  class ApiV2
    BASE_URL = "https://api.tiny.com.br/api2/".freeze

    class Error < StandardError; end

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

    # nota.fiscal.incluir.php: cria a nota (sem enviar à SEFAZ). => { "id" =>, "numero" =>, "serie" => }
    def create_invoice(nota)
      # LUNNA_ERP_WRITES=off (o Lunna local): nada é gravado no Olist de verdade daqui
      raise Error, "simulado: este ambiente não grava no ERP (LUNNA_ERP_WRITES=off)" if ENV["LUNNA_ERP_WRITES"].to_s.downcase == "off"

      retorno = post("nota.fiscal.incluir.php", nota: { nota_fiscal: nota }.to_json)["retorno"].to_h
      list = retorno["registros"].is_a?(Hash) ? [ retorno["registros"] ] : Array(retorno["registros"])
      registro = list.map { |r| r.is_a?(Hash) && r["registro"] ? r["registro"] : r }.first.to_h
      errors = (Array(retorno["erros"]) + Array(registro["erros"])).filter_map { |e| e.is_a?(Hash) ? e["erro"] : e }.join("; ")
      raise Error, errors.presence || "o Olist não criou a nota" unless retorno["status"] == "OK" && registro["id"].present?

      registro.slice("id", "numero", "serie")
    rescue Faraday::Error, JSON::ParserError => e
      raise Error, "Olist não respondeu (#{e.class.name.demodulize})"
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
