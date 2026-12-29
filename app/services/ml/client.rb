# Cliente HTTP da API do Mercado Livre (SPEC 3), quase todo de leitura; a única escrita é a da seção Promoções
# (aderir/sair de promoção), sem retentativa automática para não aplicar duas vezes. Recebe o
# access_token já válido de UMA conta — não renova token nem grava no banco
# (usado dentro de threads pela sincronização). 401 vira erro normal.
module Ml
  class Client
    class Error < StandardError
      attr_reader :status, :path

      def initialize(status:, path:, body: nil)
        @status = status
        @path = path
        detail = body.presence && " — #{body}"
        super("Ml::Client: #{status || "falha de conexão"} em #{path}#{detail}")
      end
    end

    class NotFound < Error; end
    # Escrita de promoções desligada neste ambiente (LUNNA_ML_PROMO_WRITES=off, ex.: o Lunna local enquanto a
    # produção aplica de verdade na mesma conta): nada é enviado ao Mercado Livre.
    class PromoWritesBlocked < Error; end
    # Emissão de DC-e desligada neste ambiente (LUNNA_ML_DCE_WRITES=off): nada é enviado ao Mercado Livre.
    class DceWritesBlocked < Error; end
    # Geração de etiquetas desligada neste ambiente (LUNNA_ML_LABEL_WRITES=off): nada é pedido ao Mercado Livre.
    class LabelWritesBlocked < Error; end

    PROMO_WRITES_BLOCKED_MESSAGE = "simulado: este ambiente não grava promoções no Mercado Livre (LUNNA_ML_PROMO_WRITES=off)"

    def self.label_writes_blocked?
      ENV["LUNNA_ML_LABEL_WRITES"].to_s.strip.downcase == "off"
    end

    def self.dce_writes_blocked?
      ENV["LUNNA_ML_DCE_WRITES"].to_s.strip.downcase == "off"
    end

    def self.promo_writes_blocked?
      ENV["LUNNA_ML_PROMO_WRITES"].to_s.strip.downcase == "off"
    end

    BASE_URL = "https://api.mercadolibre.com"
    OPEN_TIMEOUT = 5
    READ_TIMEOUT = 20
    MAX_ATTEMPTS = 3
    BODY_EXCERPT_SIZE = 200

    # Campos do multiget (SPEC 3, item 5), na ordem exata da spec.
    ITEM_ATTRIBUTES = %w[
      id title status sub_status price original_price available_quantity sold_quantity
      listing_type_id category_id shipping catalog_listing permalink thumbnail
      seller_custom_field inventory_id attributes variations pictures video_id health date_created last_updated
      catalog_product_id item_relations user_product_id family_name family_id
    ].join(",")

    def initialize(access_token:, sleeper: ->(seconds) { sleep(seconds) })
      @access_token = access_token
      @sleeper = sleeper
    end

    def me
      get("/users/me")
    end

    def items_scan(seller_id, scroll_id: nil)
      params = { search_type: "scan", limit: 100 }
      params[:scroll_id] = scroll_id if scroll_id
      get("/users/#{seller_id}/items/search", params)
    end

    # Vários anúncios numa chamada. O /items?ids= está sendo descontinuado pelo ML (aviso na documentação "Busca de itens":
    # migrar até 25/10/2026; desde 02/12/2026 o ML recusa às vezes com 403 "Resource deprecated"). Caminho principal:
    # /items/bulk?ids= (campos com o prefixo body.); recusado, tenta de novo com espera curta; persistindo, lê um a um.
    # Devolve sempre [{ "code" =>, "body" => }] na ordem dos ids. read_stats conta o caminho usado (para as notas).
    BULK_ATTRIBUTES = ITEM_ATTRIBUTES.split(",").map { |a| "body.#{a}" }.join(",")
    BULK_RETRIES = 2

    def items_multiget(ids)
      attempt = 0
      begin
        attempt += 1
        rows = get("/items/bulk", ids: ids.join(","), attributes: BULK_ATTRIBUTES)
        read_stats[:bulk] += 1
        read_stats[:retried] += 1 if attempt > 1
        normalize_bulk(rows, ids)
      rescue Error => e
        raise if e.is_a?(NotFound) && ids.size == 1
        if attempt <= BULK_RETRIES
          @sleeper.call(1.5 * attempt)
          retry
        end
        read_stats[:single] += 1
        read_stats[:last_refusal] = e.message.to_s.first(160)
        ids.map { |id| single_item(id) } # a recusa persistiu: um a um
      end
    end

    def read_stats = @read_stats ||= Hash.new(0)

    # Estoque do Full (Fulfillment) de um inventory_id.
    def fulfillment_stock(inventory_id)
      get("/inventories/#{inventory_id}/stock/fulfillment")
    end

    # Operações de estoque do Full de um inventory_id (vendas, transferências, recebimentos de envio = INBOUND_RECEPTION).
    # Cota curta no ML (429 "over_quota"): usar só para os envios a caminho.
    def fulfillment_operations(seller_id, inventory_id, date_from:, date_to:, scroll: nil)
      params = { seller_id: seller_id, inventory_id: inventory_id, date_from: date_from.to_date.iso8601, date_to: date_to.to_date.iso8601 }
      params[:scroll] = scroll if scroll.present?
      get("/stock/fulfillment/operations/search", params)
    end

    def item_visits(item_id)
      get("/items/#{item_id}/visits/time_window", last: 60, unit: "day")
    end

    # field: :created (pedidos criados desde `from`) ou :updated (alterados desde `from`, inclusive os antigos).
    def orders_search(seller_id, from:, offset:, field: :created)
      get("/orders/search",
        seller: seller_id,
        "order.date_#{field == :updated ? "last_updated" : "created"}.from" => from.iso8601,
        sort: "date_desc",
        limit: 50,
        offset: offset)
    end

    # Central de Promoções: promoções da conta e ofertas de um anúncio (candidato, ativa, pendente).
    def seller_promotions(user_id)
      get("/seller-promotions/users/#{user_id}", app_version: "v2")
    end

    def item_promotions(item_id)
      get("/seller-promotions/items/#{item_id}", app_version: "v2")
    end

    # Entra numa promoção (corpo conforme o tipo: promotion_id, promotion_type, deal_price ou offer_id…).
    def join_promotion(item_id, body)
      guard_promo_write!("/seller-promotions/items/#{item_id}")
      write(:post, "/seller-promotions/items/#{item_id}", { app_version: "v2" }, body)
    end

    # Fotos do anúncio (Curva ABC > Fotos): [{ "id", "secure_url", "max_size" }], na ordem do anúncio.
    def item_pictures(item_id)
      Array(item_info(item_id)["pictures"])
    end

    # O que a publicação de fotos precisa saber do anúncio (catálogo, produto do vendedor, fotos, situação).
    def item_info(item_id)
      get("/items/#{item_id}", attributes: "id,pictures,catalog_listing,user_product_id,status")
    end

    # Anúncios do vendedor que são do mesmo produto (user_product_id): o de catálogo e o(s) tradicional(is).
    def items_by_user_product(seller_id, user_product_id)
      Array(get("/users/#{seller_id}/items/search", user_product_id: user_product_id)["results"])
    end

    # Sobe uma imagem para o Mercado Livre (multipart) => { "id" => "...", ... }. Escrita: uma tentativa só.
    def upload_picture(bytes, filename:, mime:)
      boundary = "LunnaBoundary#{SecureRandom.hex(12)}"
      body = +""
      body << "--#{boundary}\r\n"
      body << "Content-Disposition: form-data; name=\"file\"; filename=\"#{filename}\"\r\n"
      body << "Content-Type: #{mime}\r\n\r\n"
      body.force_encoding(Encoding::BINARY)
      body << bytes.b << "\r\n--#{boundary}--\r\n".b
      response = connection.post("/pictures/items/upload", body, "Content-Type" => "multipart/form-data; boundary=#{boundary}")
      return JSON.parse(response.body) if success?(response)

      raise_for(response, "/pictures/items/upload")
    rescue Faraday::ConnectionFailed, Faraday::TimeoutError => e
      raise Error.new(status: nil, path: "/pictures/items/upload", body: e.message)
    end

    # Troca a lista de fotos do anúncio (as que ficam + as novas), por id, na ordem dada.
    def update_item_pictures(item_id, picture_ids)
      write(:put, "/items/#{item_id}", {}, { pictures: picture_ids.map { |id| { id: id } } })
    end

    # Última nota fiscal do envio (venda ou, depois que o produto volta no Full, a de "Devolução de mercadorias").
    def invoice_by_shipment(seller_id, shipping_id)
      get("/users/#{seller_id}/invoices/shipments/#{shipping_id}")
    end

    # Planejamento de reposição do Full (seção Estoque): recomendações por User Product, 20 por página.
    def full_replenishment(seller_id, offset: 0)
      get("/marketplace/fbm/sellers/#{seller_id}/user-products/replenishment", country: "BR", offset: offset)
    end

    # Dados públicos de um usuário do ML (apelido de quem perguntou).
    def user(user_id)
      get("/users/#{user_id}")
    end

    # Anúncio completo (título, family_name, user_product_id, vendas, atributos) para editar título e ficha técnica.
    def item_full(item_id)
      get("/items/#{item_id}")
    end

    # com os atributos de cada variação (SELLER_SKU da variação), para replicar fotos por variação (15/12/2026)
    def item_with_variation_attrs(item_id)
      get("/items/#{item_id}", { include_attributes: "all" })
    end

    # Categorias principais do site (primeiro nível da árvore).
    def root_categories = get("/sites/MLB/categories")

    # Dados da categoria (settings.max_title_length).
    def category(category_id)
      get("/categories/#{category_id}")
    end

    # Curva ABC > Alterar título / ficha técnica (admin, com confirmação, registrado em ml_item_edits).
    # Modelo User Products: o título vem do family_name; modelo antigo: title. Ficha: attributes.
    def update_item(item_id, body)
      write(:put, "/items/#{item_id}", {}, body)
    end

    # Seção Perguntas: perguntas dos anúncios do vendedor, as mais novas primeiro (status opcional, ex.: UNANSWERED).
    def questions_search(seller_id, offset: 0, limit: 50, status: nil)
      get("/questions/search", { seller_id: seller_id, api_version: 4, offset: offset, limit: limit,
                                 sort_fields: "date_created", sort_types: "DESC", status: status }.compact)
    end

    # Apaga a pergunta do anúncio (some para todos no ML). Escrita: admin, com confirmação.
    def delete_question(question_id)
      write(:delete, "/questions/#{question_id}", {})
    end

    def question(question_id)
      get("/questions/#{question_id}", api_version: 4)
    end

    # Responde a pergunta (o ML entrega ao comprador). Escrita: admin, com confirmação, registrada em ml_question_answers.
    def answer_question(question_id, text)
      write(:post, "/answers", {}, { question_id: question_id, text: text })
    end

    # Seção Mensagens (pós-venda): conversas com mensagem não lida.
    def messages_unread
      get("/messages/unread", { role: "seller", tag: "post_sale" })
    end

    # Mensagens de uma conversa (pack ou pedido), SEM marcar como lidas.
    def pack_messages(seller_id, pack_id, offset: 0, limit: 50)
      get("/messages/packs/#{pack_id}/sellers/#{seller_id}", { tag: "post_sale", mark_as_read: false, offset: offset, limit: limit })
    end

    # Envia mensagem ao comprador (até 350 caracteres). Escrita: admin, com confirmação, registrada em ml_message_sends.
    # path: caminho da conversa quando não é a padrão (ex.: ".../conversations/ai-seller", conversa com o assistente do ML).
    # attachments: ids devolvidos por upload_message_attachment (21/12/2026)
    def send_pack_message(seller_id, pack_id, buyer_id, text, path: nil, attachments: [])
      body = { from: { user_id: seller_id.to_i }, to: { user_id: buyer_id.to_i }, text: text }
      body[:attachments] = attachments if attachments.present?
      write(:post, path.present? ? "/messages#{path}" : "/messages/packs/#{pack_id}/sellers/#{seller_id}", { tag: "post_sale" }, body)
    end

    # Anexo de mensagem de pós-venda (multipart, campo "file") => { "id" => "..." }. Só guarda o arquivo no ML: nada vai
    # ao comprador até a mensagem ser enviada com o id. Escrita: uma tentativa só.
    def upload_message_attachment(bytes, filename:, mime:)
      upload_file("/messages/attachments?tag=post_sale&site_id=MLB", bytes, filename: filename, mime: mime)
    end

    # Sai de uma promoção do anúncio.
    def leave_promotion(item_id, promotion_type:, promotion_id: nil, offer_id: nil)
      params = { app_version: "v2", promotion_type: promotion_type, promotion_id: promotion_id, offer_id: offer_id }.compact
      guard_promo_write!("/seller-promotions/items/#{item_id}")
      write(:delete, "/seller-promotions/items/#{item_id}", params)
    end

    # Anúncio de catálogo: se está ganhando a vitrine do produto (status winning, sharing_first_place, competing…).
    def price_to_win(item_id)
      get("/items/#{item_id}/price_to_win", { siteId: "MLB", version: "v2" })
    end

    # Reclamação/mediação de um pedido (cancelamento, reclamação, devolução).
    def claim(claim_id)
      get("/post-purchase/v1/claims/#{claim_id}")
    end

    def claim_reason(reason_id)
      get("/post-purchase/v1/claims/reasons/#{reason_id}")
    end

    # Seção Reclamações: todas as reclamações em que o vendedor responde (cancelamentos, mediações, devoluções).
    def claims_search(seller_id, offset: 0, limit: 100, sort: "date_created:desc")
      get("/post-purchase/v1/claims/search", { player_role: "respondent", player_user_id: seller_id, offset: offset, limit: limit, sort: sort })
    end

    # Partes de uma reclamação: detail, messages, status_history, actions-history, expected-resolutions, evidences,
    # changes, affects-reputation.
    CLAIM_SUBS = %w[detail messages status_history actions-history expected-resolutions evidences changes affects-reputation].freeze
    def claim_sub(claim_id, path)
      raise ArgumentError, "parte inválida: #{path}" unless CLAIM_SUBS.include?(path)

      get("/post-purchase/v1/claims/#{claim_id}/#{path}")
    end

    # Responde na reclamação (escrita no ML, não se desfaz): receiver_role "complainant" (comprador) ou "mediator".
    # attachments: nomes devolvidos por upload_claim_attachment ("filename"), 29/12/2026.
    def claim_send_message(claim_id, receiver_role:, message:, attachments: [])
      body = { receiver_role: receiver_role, message: message }
      body[:attachments] = attachments if attachments.present?
      write(:post, "/post-purchase/v1/claims/#{claim_id}/actions/send-message", {}, body)
    end

    # Anexo de resposta da reclamação (multipart, campo "file") => { "user_id", "filename", "render_url" }. Só guarda o
    # arquivo no ML: nada vai ao comprador até a mensagem ser enviada com o filename. Escrita: uma tentativa só.
    def upload_claim_attachment(claim_id, bytes, filename:, mime:)
      upload_file("/post-purchase/v1/claims/#{claim_id}/attachments", bytes, filename: filename, mime: mime)
    end

    # Arquivo anexado numa mensagem da reclamação (foto ou PDF do comprador, do mediador ou do vendedor). Só leitura.
    # => { body: bytes, content_type: }
    def claim_attachment_download(claim_id, filename)
      path = "/post-purchase/v1/claims/#{claim_id}/attachments/#{ERB::Util.url_encode(filename)}/download"
      response = connection.get(path)
      return { body: response.body, content_type: response.headers["content-type"].to_s } if success?(response)

      raise_for(response, path)
    rescue Faraday::ConnectionFailed, Faraday::TimeoutError => e
      raise Error.new(status: nil, path: path, body: e.message)
    end

    # Resolve a reclamação (escrita no ML, não se desfaz): allow_return, refund, partial_refund (percentage), open_dispute.
    CLAIM_RESOLUTIONS = { "allow_return" => "expected-resolutions/allow-return", "refund" => "expected-resolutions/refund",
                          "partial_refund" => "expected-resolutions/partial-refund", "open_dispute" => "actions/open-dispute" }.freeze
    def claim_resolve(claim_id, action, percentage: nil)
      path = CLAIM_RESOLUTIONS.fetch(action)
      write(:post, "/post-purchase/v1/claims/#{claim_id}/#{path}", {}, action == "partial_refund" ? { percentage: percentage } : nil)
    end

    # Extrato de faturamento da conta (card Devoluções): períodos e as linhas de um período (5 chamadas/min no ML).
    def billing_periods(limit: 2)
      Array(get("/billing/integration/monthly/periods", group: "ML", document_type: "BILL", offset: 0, limit: limit)["results"])
    end

    def billing_details(period_key, limit: 1000, offset: 0)
      get("/billing/integration/periods/key/#{period_key}/group/ML/details", document_type: "BILL", limit: limit, offset: offset)
    end

    # Quanto o vendedor paga pelo frete da devolução, se oferecer a devolução: { currency_id, amount } (0 = grátis).
    def claim_return_cost(claim_id)
      get("/post-purchase/v1/claims/#{claim_id}/charges/return-cost")
    end

    # Percentuais/valores possíveis de reembolso parcial: { available_offers: [{ amount, percentage }], recommendations, restrictions }.
    def claim_partial_refund_offers(claim_id)
      get("/post-purchase/v1/claims/#{claim_id}/partial-refund/available-offers")
    end

    # Devolução ligada à reclamação (404 quando não há).
    def claim_return(claim_id)
      get("/post-purchase/v2/claims/#{claim_id}/returns")
    end

    def shipment(shipment_id)
      get("/shipments/#{shipment_id}")
    end

    # Faturamento do comprador do pedido (nome, CPF/CNPJ, endereço; o Lunna guarda só nome, documento e cidade/UF).
    def billing_info(order_id)
      get("/orders/#{order_id}/billing_info")
    end

    # Faturamento de cada venda, em lote: "sale_fee" => { gross, net, rebate } (tarifa cheia, cobrada e o rebate do ML).
    def order_billing_details(order_ids)
      get("/billing/integration/group/ML/order/details", order_ids: Array(order_ids).join(","), limit: 250)
    end

    def shipment_costs(shipment_id)
      get("/shipments/#{shipment_id}/costs")
    end

    # DC-e (Declaração de Conteúdo Eletrônica) da venda, conta CPF/PJ não contribuinte, site MLB (28/12/2026). Emitir
    # gera um documento fiscal de verdade e não tem volta: uma tentativa só (write), sem corpo. => { "id" => cobertura }
    def dce_emit(order_id)
      path = "/mlb/order/#{Integer(order_id)}/dce/emission"
      raise DceWritesBlocked.new(status: nil, path: path, body: "simulado: este ambiente não emite DC-e (LUNNA_ML_DCE_WRITES=off)") if self.class.dce_writes_blocked?

      write(:post, path, {})
    end

    # Situação da DC-e: "status" (COVERED quando emitida), "documents" [{ dce_key, document_type DCE/CTE, status, files }].
    # Venda sem DC-e: 404 com {"coverages":[]} (NotFound). A DC-e é do envio: as vendas do mesmo carrinho trazem a mesma.
    def dce_info(order_id)
      get("/mlb/order/#{Integer(order_id)}/dce/info")
    end

    # Arquivo da DC-e ou do CT-e (pdf, xml, json), no corpo da resposta. => [corpo, content-type]
    def dce_file(order_id, key, doctype)
      path = "/mlb/order/#{Integer(order_id)}/dce/info/#{ERB::Util.url_encode(key)}"
      response = connection.get(path, { doctype: doctype })
      raise_for(response, path) unless success?(response)

      [ response.body, response.headers["content-type"] ]
    rescue Faraday::ConnectionFailed, Faraday::TimeoutError => e
      raise Error.new(status: nil, path: path, body: e.message)
    end

    # Etiquetas de envio (28/12/2026): GET /shipment_labels, até 50 envios por chamada, num arquivo só (PDF; "zpl2" vem
    # num .zip para impressora Zebra). Não cria documento fiscal, mas muda o envio no ML (ready_to_print → printed): por
    # isso uma tentativa só e o bloqueio LUNNA_ML_LABEL_WRITES=off. => [corpo, content-type]
    def shipment_labels(shipping_ids, response_type: "pdf")
      path = "/shipment_labels"
      raise LabelWritesBlocked.new(status: nil, path: path, body: "simulado: este ambiente não gera etiquetas (LUNNA_ML_LABEL_WRITES=off)") if self.class.label_writes_blocked?

      response = connection.get(path, { shipment_ids: Array(shipping_ids).map { |id| Integer(id) }.join(","), response_type: response_type })
      raise_for(response, path, size: 2000) unless success?(response)

      [ response.body, response.headers["content-type"] ]
    rescue Faraday::ConnectionFailed, Faraday::TimeoutError => e
      raise Error.new(status: nil, path: path, body: e.message)
    end

    # Prazo de postagem do envio: "expected_date" (até quando o vendedor deve postar) e "status" (on_time, delayed...).
    def shipment_sla(shipment_id)
      get("/shipments/#{shipment_id}/sla")
    end

    # Rota no singular (`/item/`, não `/items/`), como na SPEC.
    def item_performance(item_id)
      get("/item/#{item_id}/performance")
    end

    def item_description(item_id)
      get("/items/#{item_id}/description")
    end

    # Curva ABC > Alterar descrição (admin, com confirmação, registrado em ml_item_edits). Só texto puro (plain_text).
    def update_description(item_id, text)
      write(:put, "/items/#{item_id}/description", { api_version: 2 }, { plain_text: text })
    end

    # Palavras mais buscadas da categoria no Mercado Livre (Curva ABC > Modelo com palavras-chave).
    def trends(category_id)
      get("/trends/MLB/#{category_id}")
    end

    # Produto do catálogo (anúncio de catálogo usa a descrição do produto: `short_description.content`).
    def catalog_product(product_id)
      get("/products/#{product_id}")
    end

    def category_attributes(category_id)
      get("/categories/#{category_id}/attributes")
    end

    def item_sale_price(item_id)
      get("/items/#{item_id}/sale_price", context: "channel_marketplace")
    end

    def listing_prices(price:, listing_type_id:, category_id:)
      get("/sites/MLB/listing_prices", price: price, listing_type_id: listing_type_id, category_id: category_id)
    end

    def shipping_free(seller_id, item_id:, free_shipping:, item_price:)
      get("/users/#{seller_id}/shipping_options/free",
        item_id: item_id, free_shipping: free_shipping, item_price: item_price, verbose: true)
    end

    def price_suggestion(item_id)
      get("/suggestions/items/#{item_id}/details")
    end

    # --- Anunciar / Publicar (30/11/2026) ---

    # Categorias prováveis para um texto (preditor do ML): [{ domain_id, domain_name, category_id, category_name }].
    def domain_discovery(query, limit: 6)
      get("/sites/MLB/domain_discovery/search", q: query, limit: limit)
    end

    # Valida o anúncio no ML sem criar nada (2xx = ok; 400 com "cause" = o que falta). => { ok:, causes: }
    def validate_item(body)
      response = connection.post("/items/validate", body.to_json, "Content-Type" => "application/json")
      return { ok: true, causes: [] } if success?(response)

      data = (JSON.parse(response.body) rescue {})
      { ok: false, status: response.status, message: data["message"].to_s, error: data["error"].to_s, causes: Array(data["cause"]) }
    rescue Faraday::ConnectionFailed, Faraday::TimeoutError => e
      raise Error.new(status: nil, path: "/items/validate", body: e.message)
    end

    # Cria o anúncio (escrita; uma tentativa só).
    def create_item(body)
      write(:post, "/items", {}, body)
    end

    # Descrição do anúncio recém-criado (texto puro).
    def create_description(item_id, text)
      write(:post, "/items/#{item_id}/description", {}, { plain_text: text })
    end

    # Anúncios do vendedor com um SKU (para não duplicar numa nova tentativa).
    def items_by_seller_sku(seller_id, sku)
      Array(get("/users/#{seller_id}/items/search", seller_sku: sku)["results"])
    end

    # Envios Flex: assinaturas da conta (status "in" = ativo) e ativação no anúncio.
    def flex_subscriptions(seller_id)
      get("/flex/sites/MLB/users/#{seller_id}/subscriptions/v1")
    end

    def flex_enable_item(item_id)
      write(:post, "/flex/sites/MLB/items/#{item_id}/v2", {})
    end

    # Custo do frete grátis estimado para um pacote, antes de existir o anúncio: dimensions "AxLxC,gramas".
    def shipping_free_estimate(seller_id, dimensions:, item_price:, listing_type_id:)
      get("/users/#{seller_id}/shipping_options/free",
          dimensions: dimensions, item_price: item_price, listing_type_id: listing_type_id, mode: "me2", condition: "new", verbose: true)
    end

    # --- Publicidade (Product Ads) ---

    ADS_METRICS = %w[
      clicks prints ctr cpc cost cvr roas acos sov units_quantity total_amount direct_amount indirect_amount
      direct_units_quantity indirect_units_quantity organic_units_quantity organic_units_amount advertising_items_quantity
    ].join(",")

    def ads_advertisers
      get("/advertising/advertisers", { product_id: "PADS" }, { "api-version" => "1" })
    end

    def ads_campaigns(advertiser_id, from:, to:, offset: 0, limit: 50)
      get("/advertising/MLB/advertisers/#{advertiser_id}/product_ads/campaigns/search",
        { date_from: from.iso8601, date_to: to.iso8601, limit: limit, offset: offset, metrics: ADS_METRICS }, { "api-version" => "2" })
    end

    # Só o detalhe da campanha traz as métricas de leilão (impression share, perdas por orçamento/classificação,
    # acos_benchmark); pedi-las em ads/search ou campaigns/search devolve 400.
    AUCTION_METRICS = %w[impression_share top_impression_share lost_impression_share_by_budget lost_impression_share_by_ad_rank
                         acos_benchmark cost total_amount].join(",")

    def ads_campaign_detail(campaign_id, from:, to:)
      get("/advertising/MLB/product_ads/campaigns/#{campaign_id}",
        { date_from: from.iso8601, date_to: to.iso8601, metrics: AUCTION_METRICS }, { "api-version" => "2" })
    end

    # Anúncios em campanha com as métricas do período; `daily: true` devolve uma linha por dia
    # (agregada, sem item) — usado com `campaign_id` para a série diária de cada campanha.
    def ads_items(advertiser_id, from:, to:, offset: 0, limit: 100, campaign_id: nil, daily: false)
      params = { date_from: from.iso8601, date_to: to.iso8601, limit: limit, offset: offset, metrics: ADS_METRICS }
      params["filters[campaign_id]"] = campaign_id if campaign_id
      params[:aggregation_type] = "DAILY" if daily
      get("/advertising/MLB/advertisers/#{advertiser_id}/product_ads/ads/search", params, { "api-version" => "2" })
    end

    private

    # resposta do /items/bulk ("status_code", "id" na raiz) ou do antigo multiget ("code") → [{ "code", "body" }] na ordem
    def normalize_bulk(rows, ids)
      by_id = Array(rows).index_by { |r| r["id"] || r.dig("body", "id") }
      ids.map do |id|
        r = by_id[id]
        next { "code" => 404, "body" => nil } unless r

        { "code" => (r["status_code"] || r["code"] || (r["body"] ? 200 : 404)).to_i, "body" => r["body"] }
      end
    end

    def single_item(id)
      { "code" => 200, "body" => get("/items/#{id}", attributes: ITEM_ATTRIBUTES) }
    rescue NotFound
      { "code" => 404, "body" => nil }
    end

    # `retry` só é válido dentro de um `rescue` — com dois motivos de repetir
    # (erro de conexão e status HTTP), o loop usa `next` pra tentar de novo.
    def get(path, params = {}, headers = {})
      attempt = 0

      loop do
        attempt += 1

        begin
          response = connection.get(path, params, headers)
        rescue Faraday::ConnectionFailed, Faraday::TimeoutError => e
          raise Error.new(status: nil, path: path, body: e.message) if attempt >= MAX_ATTEMPTS

          @sleeper.call(0.9 * attempt)
          next
        end

        return JSON.parse(response.body) if success?(response)
        raise_for(response, path) unless retryable?(response.status)

        if attempt < MAX_ATTEMPTS
          @sleeper.call(0.9 * attempt)
          next
        end

        raise_for(response, path)
      end
    end

    def success?(response)
      (200...300).cover?(response.status)
    end

    # 409 em leitura = "internal capacity constraints" (Central de Promoções sob carga): vale tentar de novo.
    def retryable?(status)
      status == 429 || status == 409 || status >= 500
    end

    def guard_promo_write!(path)
      raise PromoWritesBlocked.new(status: nil, path: path, body: PROMO_WRITES_BLOCKED_MESSAGE) if self.class.promo_writes_blocked?
    end

    # Escrita: uma tentativa só (repetir poderia aplicar duas vezes); a resposta vazia vira {}.
    def write(method, path, params, body = nil)
      response = connection.run_request(method, path, body&.to_json, body ? { "Content-Type" => "application/json" } : {}) do |req|
        req.params.update(params.transform_keys(&:to_s))
      end
      if success?(response)
        return {} if response.body.blank?

        # algumas escritas respondem texto puro (ex.: DELETE /questions → "Question deleted.")
        return (JSON.parse(response.body) rescue { "message" => response.body.to_s })
      end

      # escrita recusada: guarda a resposta inteira (até 4 KB), para a tela mostrar o motivo do ML
      raise_for(response, path, size: 4000)
    rescue Faraday::ConnectionFailed, Faraday::TimeoutError => e
      raise Error.new(status: nil, path: path, body: e.message)
    end

    # Sobe um arquivo (multipart, campo "file"). Escrita: uma tentativa só.
    def upload_file(path, bytes, filename:, mime:)
      boundary = "LunnaBoundary#{SecureRandom.hex(12)}"
      body = +""
      body << "--#{boundary}\r\n"
      body << "Content-Disposition: form-data; name=\"file\"; filename=\"#{filename.to_s.tr('"', '')}\"\r\n"
      body << "Content-Type: #{mime}\r\n\r\n"
      body.force_encoding(Encoding::BINARY)
      body << bytes.b << "\r\n--#{boundary}--\r\n".b
      response = connection.post(path, body, "Content-Type" => "multipart/form-data; boundary=#{boundary}")
      return JSON.parse(response.body) if success?(response)

      raise_for(response, path.split("?").first, size: 2000)
    rescue Faraday::ConnectionFailed, Faraday::TimeoutError => e
      raise Error.new(status: nil, path: path.split("?").first, body: e.message)
    end

    def raise_for(response, path, size: BODY_EXCERPT_SIZE)
      klass = response.status == 404 ? NotFound : Error
      raise klass.new(status: response.status, path: path, body: short_body(response.body, size))
    end

    def short_body(body, size = BODY_EXCERPT_SIZE)
      body.to_s.byteslice(0, size).to_s.scrub("")
    end

    def connection
      @connection ||= Faraday.new(url: BASE_URL) do |f|
        f.options.open_timeout = OPEN_TIMEOUT
        f.options.timeout = READ_TIMEOUT
        f.headers["Authorization"] = "Bearer #{@access_token}"
        f.adapter Faraday.default_adapter
      end
    end
  end
end
