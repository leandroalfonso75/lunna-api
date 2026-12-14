# Cotação do dólar em reais para mostrar custos em R$ (imagens com IA cobradas em US$ pela OpenRouter; pedido do usuário
# em 25/11/2026). Desde 14/12/2026 a fonte é a PTAX de venda do Banco Central (API pública Olinda, sem chave): a última
# cotação dos últimos 7 dias (fim de semana e feriado usam o último dia útil). Busca uma vez por dia (Rails.cache); se o
# BCB falhar, tenta a AwesomeAPI; sem nenhuma, usa a última que deu certo e, sem nada, devolve nil (a tela mostra em US$).
module Fx
  class UsdBrl
    PTAX = "https://olinda.bcb.gov.br/olinda/servico/PTAX/versao/v1/odata/CotacaoDolarPeriodo(dataInicial=@dataInicial,dataFinalCotacao=@dataFinalCotacao)".freeze
    AWESOME = URI("https://economia.awesomeapi.com.br/json/last/USD-BRL")
    MUTEX = Mutex.new

    class << self
      def rate = info&.dig(:rate)

      # { rate:, date: "2026-12-12", source: "PTAX (Banco Central)" } ou nil
      def info
        MUTEX.synchronize do
          key = "fx/usd_brl/#{Date.current.iso8601}"
          cached = Rails.cache.read(key)
          return cached if cached

          fresh = fetch_ptax || fetch_awesome
          if fresh
            Rails.cache.write(key, fresh, expires_in: 26.hours)
            @last = fresh
          end
          fresh || @last
        end
      end

      def reset! = MUTEX.synchronize { @last = nil; Rails.cache.delete("fx/usd_brl/#{Date.current.iso8601}") }

      private

      def fetch_ptax
        from = 7.days.ago.to_date.strftime("%m-%d-%Y")
        to = Date.current.strftime("%m-%d-%Y")
        uri = URI("#{PTAX}?@dataInicial='#{from}'&@dataFinalCotacao='#{to}'&$format=json&$orderby=dataHoraCotacao%20desc&$top=1")
        res = get(uri)
        row = res && Array(JSON.parse(res)["value"]).first
        value = row && row["cotacaoVenda"].to_f
        return nil unless value&.positive?

        { rate: value.round(4), date: row["dataHoraCotacao"].to_s[0, 10], source: "PTAX (Banco Central)" }
      rescue StandardError => e
        Rails.logger.warn("Fx::UsdBrl PTAX: #{e.class} #{e.message}")
        nil
      end

      def fetch_awesome
        res = get(AWESOME)
        value = res && JSON.parse(res).dig("USDBRL", "ask").to_f
        value&.positive? ? { rate: value.round(4), date: Date.current.iso8601, source: "AwesomeAPI" } : nil
      rescue StandardError => e
        Rails.logger.warn("Fx::UsdBrl AwesomeAPI: #{e.class} #{e.message}")
        nil
      end

      def get(uri)
        res = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 3, read_timeout: 4) { |http| http.get(uri.request_uri) }
        res.is_a?(Net::HTTPSuccess) ? res.body : nil
      end
    end
  end
end
