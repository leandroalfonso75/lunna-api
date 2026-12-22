# Cliente HTTP da API v3 do Olist ERP (antigo Tiny). Recebe a conexão da
# empresa, garante um access_token válido (renova perto de expirar) e fala com
# o ERP. Leituras (GET) repetem em 429/5xx. ESCRITAS (PUT/POST) NUNCA repetem
# sozinhas: repetir um lançamento de estoque duplicaria a movimentação.
module Olist
  class Client
    class Error < StandardError
      attr_reader :status, :path, :body

      def initialize(status:, path:, body: nil)
        @status = status
        @path = path
        @body = body
        detail = body.presence && " — #{body}"
        super("Olist::Client: #{status || "falha de conexão"} em #{path}#{detail}")
      end
    end

    class NotFound < Error; end
    # 403: o app do Olist não tem permissão para este recurso (liberar no painel e reautorizar).
    class Forbidden < Error; end

    BASE_URL = "https://api.tiny.com.br/public-api/v3".freeze
    OPEN_TIMEOUT = 5
    READ_TIMEOUT = 30
    MAX_ATTEMPTS = 3
    MAX_ATTEMPTS_429 = 4
    MAX_WAIT_429 = 15
    BODY_EXCERPT_SIZE = 1000
    PAGE_SIZE = 100
    MAX_PAGES = 500

    STOCK_TYPES = { "B" => "Balanço", "E" => "Entrada", "S" => "Saída" }.freeze

    def initialize(connection, sleeper: ->(seconds) { sleep(seconds) })
      @connection = connection
      @sleeper = sleeper
    end

    # --- Leituras -----------------------------------------------------------

    # Listagem de produtos (GET /produtos). `params`: nome, codigo, gtin,
    # situacao (A/I/E), dataCriacao, dataAlteracao, limit, offset.
    # Notas fiscais de entrada (GET /notas?tipo=E): Reclamações › Devoluções procura a nota de devolução da venda.
    def entry_notes(params = {})
      get("/notas", params.merge(tipo: "E"))
    end

    # Nota de devolução (22/12/2026): nota de venda pelo nº do pedido no marketplace, detalhe, contato e estoque da nota.
    def invoices(params = {}) = get("/notas", params)
    def invoice(id) = get("/notas/#{Integer(id)}")
    def contact(id) = get("/contatos/#{Integer(id)}")
    def launch_invoice_stock(id) = write(:post, "/notas/#{Integer(id)}/lancar-estoque", {})
    def reverse_invoice_stock(id) = write(:post, "/notas/#{Integer(id)}/estornar-estoque", {})

    def products(params = {})
      get("/produtos", params)
    end

    def product(id)
      get("/produtos/#{Integer(id)}")
    end

    # Histórico de custos do produto (GET /produtos/{id}/custos).
    def product_costs(id, params = {})
      get("/produtos/#{Integer(id)}/custos", params)
    end

    # Composição de um kit (GET /produtos/{id}/kit): [{ produto: { id, sku }, quantidade }].
    def product_kit(id)
      get("/produtos/#{Integer(id)}/kit")
    end

    # Saldos de estoque de todos os produtos (GET /estoque).
    def stock(params = {})
      get("/estoque", params)
    end

    def product_stock(id)
      get("/estoque/#{Integer(id)}")
    end

    # Movimentações de estoque do produto (GET /estoque/{id}/logs-movimentacao).
    def stock_movements(id, params = {})
      get("/estoque/#{Integer(id)}/logs-movimentacao", params)
    end

    # Todas as movimentações do produto (todas as páginas).
    def all_stock_movements(id)
      items = []
      MAX_PAGES.times do |page|
        result = stock_movements(id, limit: PAGE_SIZE, offset: page * PAGE_SIZE)
        batch = result["itens"] || []
        items.concat(batch)
        total = result.dig("paginacao", "total")
        break if batch.empty? || (total && items.size >= total)
      end
      items
    end

    # Percorre todas as páginas de uma listagem (`:products` ou `:stock`) e
    # devolve todos os itens. Para no total informado ou numa página vazia.
    def all(listing, **params)
      items = []
      MAX_PAGES.times do |page|
        result = public_send(listing, params.merge(limit: PAGE_SIZE, offset: page * PAGE_SIZE))
        batch = result["itens"] || []
        items.concat(batch)
        total = result.dig("paginacao", "total")
        break if batch.empty? || (total && items.size >= total)
      end
      items
    end

    # --- Escritas (nunca repetem sozinhas) -----------------------------------

    # PUT /produtos/{id}/preco
    # Exclui o cadastro do produto no Olist (DELETE /produtos/{idProduto}, 204). Irreversível: só pela ação
    # "Excluir" da seção Produtos, com a escolha explícita do usuário.
    def delete_product(id)
      path = "/produtos/#{Integer(id)}"
      ensure_usable!(path)
      response = http.delete(path.delete_prefix("/")) { |req| authorize(req) }
      return {} if (200...300).cover?(response.status)

      raise_for(response, path)
    rescue Faraday::ConnectionFailed, Faraday::TimeoutError => e
      raise Error.new(status: nil, path: path, body: e.message)
    end

    # Edição da ficha (28/11/2026). PUT /produtos/{id}: o objeto inteiro (quem chama relê o produto antes e só troca o
    # que mudou). PUT /produtos/{id}/variacoes/{idVariacao}. PUT /produtos/{id}/kit: [{ produto: { id }, quantidade }].
    def update_product(id, body) = write(:put, "/produtos/#{Integer(id)}", body)

    # --- nota fiscal a partir da venda (17/12/2026): a API só gera nota a partir de um pedido ---
    def orders(params = {}) = get("/pedidos", params)
    def order(id) = get("/pedidos/#{Integer(id)}")
    def contacts(params = {}) = get("/contatos", params)
    def create_contact(body) = write(:post, "/contatos", body)
    def create_order(body) = write(:post, "/pedidos", body)
    def generate_invoice(order_id, model: 55) = write(:post, "/pedidos/#{Integer(order_id)}/gerar-nota-fiscal", { modelo: model })
    def authorize_invoice(invoice_id) = write(:post, "/notas/#{Integer(invoice_id)}/emitir", { enviarEmail: false })
    def invoice_link(invoice_id) = get("/notas/#{Integer(invoice_id)}/link")
    def add_order_markers(order_id, names) = write(:post, "/pedidos/#{Integer(order_id)}/marcadores", names.map { |n| { descricao: n } })
    # situação do pedido: 5 = Enviada (ver AtualizarSituacaoPedidoModelRequest)
    def update_order_status(order_id, status) = write(:put, "/pedidos/#{Integer(order_id)}/situacao", { situacao: status })
    # Cria o produto no Olist (exportação do produto criado no Lunna, 11/12/2026): POST /produtos com o mesmo formato do GET.
    def create_product(body) = write(:post, "/produtos", body)
    def update_variation(id, variation_id, body) = write(:put, "/produtos/#{Integer(id)}/variacoes/#{Integer(variation_id)}", body)
    def update_kit(id, items) = write(:put, "/produtos/#{Integer(id)}/kit", items)

    def update_price(id, price:, promo_price: nil)
      body = { preco: price }
      body[:precoPromocional] = promo_price unless promo_price.nil?
      write(:put, "/produtos/#{Integer(id)}/preco", body)
    end

    # POST /estoque/{id} — lança uma movimentação: B balanço (define o saldo),
    # E entrada ou S saída.
    def post_stock(id, type:, quantity:, unit_price:, note: nil, deposit_id: nil, date: nil)
      raise ArgumentError, "tipo de estoque inválido" unless STOCK_TYPES.key?(type)

      body = { tipo: type, quantidade: quantity, precoUnitario: unit_price }
      body[:observacoes] = note if note.present?
      body[:data] = date if date.present?
      body[:deposito] = { id: Integer(deposit_id) } if deposit_id.present?
      write(:post, "/estoque/#{Integer(id)}", body)
    end

    private

    def get(path, params = {})
      ensure_usable!(path)
      attempt = 0

      loop do
        attempt += 1

        begin
          response = http.get(path.delete_prefix("/"), params) { |req| authorize(req) }
        rescue Faraday::ConnectionFailed, Faraday::TimeoutError => e
          raise Error.new(status: nil, path: path, body: e.message) if attempt >= MAX_ATTEMPTS

          @sleeper.call(0.9 * attempt)
          next
        end

        return parse(response.body) if (200...300).cover?(response.status)

        # excesso de consultas (429): mais paciência que nos erros 5xx, respeitando o Retry-After do Olist (14/12/2026)
        limit = response.status == 429 ? MAX_ATTEMPTS_429 : MAX_ATTEMPTS
        raise_for(response, path) unless retryable?(response.status) && attempt < limit

        @sleeper.call(response.status == 429 ? wait_429(response, attempt) : 0.9 * attempt)
      end
    end

    # espera antes de tentar de novo depois de um 429: o Retry-After (segundos) se vier, senão 2, 4, 8 s (até 15 s)
    def wait_429(response, attempt)
      header = response.headers && response.headers["retry-after"].to_s
      seconds = header.match?(/\A\d+\z/) ? header.to_i : 2**attempt
      seconds.clamp(1, MAX_WAIT_429)
    end

    # Uma única tentativa: se falhar (inclusive por timeout), o chamador decide.
    def write(verb, path, body)
      # LUNNA_ERP_WRITES=off (o Lunna local, 11/12/2026): nada é gravado no Olist de verdade daqui
      raise Error.new(status: nil, path: path, body: "simulado: este ambiente não grava no ERP (LUNNA_ERP_WRITES=off)") if ENV["LUNNA_ERP_WRITES"].to_s.downcase == "off"

      ensure_usable!(path)

      response = http.public_send(verb, path.delete_prefix("/")) do |req|
        authorize(req)
        req.headers["Content-Type"] = "application/json"
        req.body = body.to_json
      end

      return parse(response.body) if (200...300).cover?(response.status)

      raise_for(response, path)
    rescue Faraday::ConnectionFailed, Faraday::TimeoutError => e
      raise Error.new(status: nil, path: path, body: e.message)
    end

    def ensure_usable!(path)
      if @connection.reauth_required?
        raise Error.new(status: 401, path: path, body: "conexão precisa ser refeita")
      end

      Olist::OAuth.refresh!(@connection)
    end

    def authorize(request)
      request.headers["Authorization"] = "Bearer #{@connection.access_token}"
    end

    def parse(body)
      body.to_s.strip.empty? ? {} : JSON.parse(body)
    end

    def retryable?(status) = status == 429 || status >= 500

    def raise_for(response, path)
      klass = { 404 => NotFound, 403 => Forbidden }.fetch(response.status, Error)
      # o Olist responde em UTF-8 sem dizer; cortar por bytes pode partir um acento (11/12/2026: erro 500 ao montar a mensagem)
      raise klass.new(status: response.status, path: path, body: response.body.to_s.dup.force_encoding(Encoding::UTF_8).byteslice(0, BODY_EXCERPT_SIZE).scrub)
    end

    def http
      @http ||= Faraday.new(url: "#{BASE_URL}/") do |f|
        f.options.open_timeout = OPEN_TIMEOUT
        f.options.timeout = READ_TIMEOUT
        f.adapter Faraday.default_adapter
      end
    end
  end
end
