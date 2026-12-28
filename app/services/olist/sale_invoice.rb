module Olist
  # Nota fiscal no ERP a partir de vendas do Lunna (pedido do usuário em 17/12/2026: registrar a saída do estoque de
  # vendas feitas por outro CNPJ). A API do Olist só gera nota a partir de um pedido, então, para cada venda:
  #   1. acha (ou cria) o contato do comprador pelo CPF/CNPJ;
  #   2. cria o pedido (sem integração) com os itens (SKU do Olist), no valor escolhido (da venda, de custo ou outro), com a
  #      observação "Saída de estoque — venda <conta> #<pedido>" e o marcador "Saída <conta>";
  #   3. gera a nota do pedido (NF-e, modelo 55), manda autorizar na SEFAZ e, autorizada, passa o pedido para "Enviado";
  #   4. guarda número, série, chave, situação e link (ErpInvoice), para mostrar na venda e não emitir duas vezes.
  # Cada venda é independente: o erro de uma não para as outras. Se um passo falhar, a nova tentativa continua de onde
  # parou (não cria outro pedido nem outra nota).
  # Carrinho (28/12/2026, pedido do dono): o ML exige uma nota por envio com todos os itens, e as vendas do mesmo carrinho
  # (pack) viajam juntas. Marcar uma venda do carrinho já leva as outras (não canceladas): um pedido e uma nota no ERP com
  # todos os produtos e o valor somado; a nota fica registrada em todas as vendas (order_ids). Se alguma venda do
  # carrinho já tem nota, nenhuma outra é emitida para ele. Endereço e documento do comprador são lidos do Mercado Livre na hora e
  # não ficam guardados no Lunna.
  class SaleInvoice
    # contato do comprador inativo ou excluído no Olist: a mensagem vai inteira para a tela
    class ContactUnusable < StandardError; end

    MODES = %w[venda custo outro].freeze
    MAX = 50
    NATURE_CACHE = 6.hours
    DEFAULT_NATURE = /venda de mercadoria/i
    SHIPPED = 5 # situação "Enviada" do pedido no Olist

    # accounts: as contas em que as vendas podem estar (uma, ou todas as da empresa em "Todas as contas"); cada venda usa
    # a sua conta (marcador, observação, custo e leitura do comprador no Mercado Livre).
    def initialize(company, accounts, user: nil, ml_client: nil, olist_client: nil)
      @company = company
      @accounts = Array(accounts)
      @user = user
      @ml_client = ml_client
      @ml_clients = {}
      @olist_client = olist_client
    end

    # Conferência antes de emitir: destinatário, itens e valores de cada nota (uma por carrinho), o que falta e as
    # naturezas de operação.
    def preview(order_ids, mode:, values: {})
      mode = normalize_mode(mode)
      carts = load_carts(order_ids)
      natures = natures_safe
      { natures: natures[:list], nature_id: natures[:default]&.dig(:id), nature_error: natures[:error],
        mode: mode, sales: carts.map { |c| sale_preview(c, mode, values) } }
    end

    # => [ { order_id:, order_ids:, ok:, message:, invoice: } ], uma por nota (carrinho).
    def emit(order_ids, mode:, values: {}, nature_id: nil)
      mode = normalize_mode(mode)
      nature = nature_for(nature_id)
      load_carts(order_ids).map { |c| emit_one(c, mode, values, nature) }
    end

    # Nota de cada venda (a emitida; sem ela, a última tentativa), da empresa toda ("Todas as contas" em Vendas). A nota
    # do carrinho aparece em todas as vendas dele.
    def self.summaries(company, order_ids)
      wanted = Array(order_ids).map(&:to_i).to_set
      by_order = Hash.new { |h, k| h[k] = [] }
      ErpInvoice.where(company_id: company.id).for_orders(order_ids).order(:created_at).each do |inv|
        inv.covered_order_ids.each { |id| by_order[id] << inv if wanted.include?(id) }
      end
      by_order.transform_values { |list| (list.find { |i| i.status == "emitida" } || list.last).summary }
    end

    private

    def normalize_mode(mode) = MODES.include?(mode.to_s) ? mode.to_s : "venda"

    def load_orders(order_ids)
      ids = Array(order_ids).map(&:to_i).uniq.first(MAX)
      MlOrder.includes(:ml_order_items, :ml_account).where(ml_account_id: @accounts.map(&:id), order_id: ids).sort_by { |o| ids.index(o.order_id) }
    end

    # Uma nota por carrinho: cada venda marcada leva as outras do mesmo carrinho (mesma conta, não canceladas). A venda
    # principal é a de menor número. => [[order, ...], ...] na ordem em que foram marcadas
    def load_carts(order_ids)
      picked = load_orders(order_ids)
      packs = picked.filter_map(&:pack_id).uniq
      siblings = packs.empty? ? [] : MlOrder.includes(:ml_order_items, :ml_account)
        .where(ml_account_id: @accounts.map(&:id), pack_id: packs).where.not(status: %w[cancelled invalid]).to_a
      picked.map do |o|
        next [ o ] unless o.pack_id

        ([ o ] + siblings.select { |s| s.pack_id == o.pack_id && s.ml_account_id == o.ml_account_id }).uniq(&:order_id).sort_by(&:order_id)
      end.uniq { |cart| cart.map(&:order_id) }
    end

    # --- conferência ---

    def sale_preview(cart, mode, values)
      lead = cart.first
      ids = cart.map(&:order_id)
      buyer = buyer_for(lead)
      lines = cart.flat_map { |o| lines_for(o, mode, values, lead) }
      existing = ErpInvoice.blocking.where(company_id: @company.id).for_orders(ids).order(:created_at).last
      problems = []
      cart.select { |o| o.status == "cancelled" }.each { |o| problems << "venda #{o.order_id} cancelada" }
      problems << "nota já emitida no ERP (nº #{existing.number || '—'})#{cart_note(existing, lead)}" if existing&.status == "emitida"
      problems << "emissão em andamento" if existing&.status == "processando"
      problems.concat(buyer[:problems])
      lines.each do |l|
        problems << "#{l[:sku] || l[:title]}: #{l[:problem]}" if l[:problem]
      end
      { order_id: lead.order_id, order_ids: ids, pack_id: lead.pack_id, date: lead.date_created,
        buyer: buyer.except(:problems), items: lines.map { |l| l.except(:olist_id, :problem) },
        total: lines.sum { |l| l[:unit].to_f * l[:quantity].to_i }.round(2),
        problems: problems.uniq, ready: problems.empty?,
        invoice: self.class.summaries(@company, ids).values.first }
    end

    # Nota antiga de outra venda do carrinho (antes de 28/12/2026 a nota era por venda).
    def cart_note(invoice, lead)
      invoice.order_id == lead.order_id ? "" : " na venda #{invoice.order_id} do carrinho"
    end

    # key: venda + anúncio (o carrinho pode ter o mesmo anúncio em vendas diferentes, ex.: duas cores). No modo "outro",
    # o valor vem de values[venda principal][key] (ou values[venda][anúncio], como antes).
    def lines_for(order, mode, values, lead = order)
      items = order.ml_order_items.to_a
      skus = items.map(&:sku).compact_blank.uniq
      products = OlistProduct.where(company_id: @company.id, sku: skus).where.not(status: "E").index_by(&:sku)
      costs = mode == "custo" ? Olist::UnitCost.for_skus(@company, skus, account: order.ml_account) : {}
      items.map do |it|
        sale_unit = it.unit_price.to_f
        cost_unit = costs[it.sku]&.value&.to_f
        key = "#{order.order_id}:#{it.item_id}"
        unit = case mode
        when "custo" then cost_unit
        when "outro" then custom_value(values, lead.order_id, key) || custom_value(values, order.order_id, it.item_id)
        else sale_unit
        end
        product = products[it.sku]
        problem = if it.sku.blank? then "sem SKU"
        elsif product.nil? then "SKU não encontrado no ERP"
        elsif mode == "custo" && cost_unit.to_f <= 0 then "sem custo"
        elsif unit.to_f <= 0 then "informe o valor"
        end
        { key: key, order_id: order.order_id, item_id: it.item_id, sku: it.sku, title: it.title, quantity: it.quantity.to_i, sale_unit: sale_unit,
          cost_unit: cost_unit, unit: unit&.round(2), olist_id: product&.olist_id, problem: problem }
      end
    end

    # values: { "<order_id>" => { "<item_id>" => valor } } (aceita vírgula decimal).
    def custom_value(values, order_id, item_id)
      v = values.to_h.with_indifferent_access.dig(order_id.to_s, item_id.to_s)
      return nil if v.blank?

      v.to_s.tr(",", ".").to_f.round(2)
    end

    # Comprador: nome, documento e endereço do faturamento da venda (sem ele, o endereço do envio).
    def buyer_for(order)
      info = begin
        ml_client(order.ml_account).billing_info(order.order_id)
      rescue Ml::Client::Error
        nil
      end
      data = billing_data(info)
      if data[:address].values_at(:street, :city, :uf, :cep).any?(&:blank?) && order.shipping_id
        ship = (ml_client(order.ml_account).shipment(order.shipping_id) rescue nil)
        data[:address] = shipping_address(ship) if ship
      end
      data[:name] ||= order.buyer_name.presence || order.buyer_nickname
      data[:doc] ||= order.buyer_doc_number
      problems = []
      problems << "comprador sem CPF/CNPJ" if data[:doc].blank?
      problems << "endereço do comprador incompleto" if data[:address].values_at(:street, :city, :uf, :cep).any?(&:blank?)
      data.merge(problems: problems)
    end

    def billing_data(response)
      info = response.is_a?(Hash) ? (response["billing_info"] || response.dig("buyer", "billing_info") || response) : {}
      extra = Array(info["additional_info"]).to_h { |x| [ x["type"], x["value"] ] }
      addr = info["address"].is_a?(Hash) ? info["address"] : {}
      name = [ extra["FIRST_NAME"] || info["name"], extra["LAST_NAME"] || info["last_name"] ].compact_blank.join(" ").squish.presence ||
             extra["BUSINESS_NAME"].presence
      doc = (info["doc_number"] || extra["DOC_NUMBER"] || info.dig("identification", "number")).to_s.gsub(/\D/, "").presence
      {
        name: name, doc: doc, doc_type: doc && (doc.size == 14 ? "CNPJ" : "CPF"),
        address: {
          street: (extra["STREET_NAME"] || addr["street_name"]).presence,
          number: (extra["STREET_NUMBER"] || addr["street_number"]).presence || "S/N",
          # complemento curto (ex.: "Apto 12"); recado de entrega longo fica de fora da nota
          complement: (extra["COMMENT"] || addr["comment"]).to_s.squish.presence&.then { |c| c.size <= 40 ? c : nil },
          district: (extra["NEIGHBORHOOD"] || addr["neighborhood"]).presence,
          city: (extra["CITY_NAME"] || addr["city_name"]).presence,
          uf: (extra["STATE_CODE"] || addr.dig("state", "code") || addr["state_code"]).to_s.sub(/\ABR-/, "").presence,
          cep: (extra["ZIP_CODE"] || addr["zip_code"]).to_s.gsub(/\D/, "").presence
        }
      }
    end

    def shipping_address(ship)
      a = ship["receiver_address"] || {}
      # o "comment" do envio é recado de entrega (ex.: "ligar para..."), não complemento do endereço: fica de fora
      { street: a["street_name"].presence, number: a["street_number"].presence || "S/N", complement: nil,
        district: a.dig("neighborhood", "name").presence, city: a.dig("city", "name").presence,
        uf: a.dig("state", "id").to_s.sub(/\ABR-/, "").presence, cep: a["zip_code"].to_s.gsub(/\D/, "").presence }
    end

    # --- naturezas de operação: a API não lista as cadastradas; o Lunna lê as dos pedidos mais recentes ---

    def natures_safe
      list = Rails.cache.fetch("olist-natures/#{@company.id}", expires_in: NATURE_CACHE) { read_natures }
      { list: list, default: list.find { |n| n[:name].to_s.match?(DEFAULT_NATURE) } || list.first, error: nil }
    rescue Olist::Client::Error => e
      { list: [], default: nil, error: "Não consegui ler as naturezas de operação do ERP: #{e.message.truncate(120)}" }
    end

    def read_natures
      ids = Array(olist_client.orders(limit: 10, orderBy: "desc")["itens"]).filter_map { |o| o["id"] }
      ids.filter_map { |id| olist_client.order(id)["naturezaOperacao"] }
         .filter_map { |n| n["id"] && { id: n["id"].to_i, name: n["nome"].presence || n["descricao"].presence || "Natureza #{n['id']}" } }
         .uniq { |n| n[:id] }
    end

    def nature_for(nature_id)
      list = natures_safe[:list]
      list.find { |n| n[:id] == nature_id.to_i } || (nature_id.present? ? { id: nature_id.to_i, name: nil } : natures_safe[:default])
    end

    # --- emissão ---

    def emit_one(cart, mode, values, nature)
      order = cart.first
      ids = cart.map(&:order_id)
      preview = sale_preview(cart, mode, values)
      record = nil
      MlOrder.transaction do
        MlOrder.lock.where(order_id: ids).order(:order_id).to_a
        if (done = ErpInvoice.blocking.where(company_id: @company.id).for_orders(ids).order(:created_at).last)
          return result(order, false, done.status == "emitida" ? "Esta venda já tem nota emitida no ERP (nº #{done.number})#{cart_note(done, order)}." : "A emissão desta venda já está em andamento.", done, ids)
        end
        return result(order, false, "Não dá para emitir: #{preview[:problems].join('; ')}.", nil, ids) unless preview[:ready]

        retry_from = ErpInvoice.where(company_id: @company.id, order_id: order.order_id, status: "erro").order(:created_at).last
        record = retry_from || ErpInvoice.new(company: @company, ml_account: order.ml_account, order_id: order.order_id)
        record.update!(status: "processando", user: @user, value_mode: mode, amount: preview[:total], error: nil, order_ids: ids,
                       items: preview[:items].map { |i| i.slice(:order_id, :item_id, :sku, :quantity, :unit) },
                       nature_id: nature&.dig(:id), nature_name: nature&.dig(:name))
      end
      run_steps(record, cart, preview, nature)
    rescue ContactUnusable => e
      record&.update!(status: "erro", error: e.message.truncate(500))
      result(order, false, e.message, record, ids)
    rescue Olist::Client::Error => e
      record&.update!(status: "erro", error: e.message.truncate(500))
      result(order, false, "O ERP recusou: #{e.message.truncate(300)}", record, ids)
    rescue StandardError => e
      Rails.logger.error("Olist::SaleInvoice #{order.order_id}: #{e.class}: #{e.message}")
      record&.update!(status: "erro", error: "#{e.class}: #{e.message}".truncate(500))
      result(order, false, "Não foi possível emitir agora: #{e.message.truncate(200)}", record, ids)
    end

    def run_steps(record, cart, preview, nature)
      order = cart.first
      warnings = []
      unless record.erp_order_id
        contact_id = contact_for(preview[:buyer])
        created = olist_client.create_order(order_body(cart, preview, contact_id, nature))
        record.update!(erp_order_id: created["id"], erp_order_number: created["numeroPedido"].to_s.presence)
        mark = marker(order)
        warnings << "não consegui pôr o marcador \"#{mark}\" no pedido" unless safely { olist_client.add_order_markers(record.erp_order_id, [ mark ]) }
      end
      unless record.invoice_id
        inv = olist_client.generate_invoice(record.erp_order_id)
        record.update!(invoice_id: inv["id"], number: inv["numero"], serie: inv["serie"])
      end
      auth = olist_client.authorize_invoice(record.invoice_id)
      situacao = auth["situacao"].to_i
      link = (olist_client.invoice_link(record.invoice_id)["link"] rescue nil) || auth["linkAcesso"]
      ok = [ 2, 6, 7, 8 ].include?(situacao)
      if ok && !safely { olist_client.update_order_status(record.erp_order_id, SHIPPED) }
        warnings << "não consegui passar o pedido #{record.erp_order_number} para \"Enviado\""
      end
      note = warnings.any? ? "Aviso: #{warnings.join('; ')}." : nil
      record.update!(status: ok ? "emitida" : "erro", access_key: auth["chaveAcesso"].presence, link: link.presence,
                     sefaz_status: ErpInvoice::SEFAZ[situacao] || situacao.to_s,
                     error: ok ? note : "SEFAZ: #{ErpInvoice::SEFAZ[situacao] || situacao}. Confira a nota no ERP.")
      together = cart.size > 1 ? " Carrinho: #{cart.size} vendas na mesma nota." : ""
      message = ok ? [ "Nota nº #{record.number} emitida (#{record.sefaz_status}).#{together}", note ].compact.join(" ") : record.error
      result(order, ok, message, record, cart.map(&:order_id))
    end

    def marker(order) = "Saída #{order.ml_account.nickname}"

    # Passo complementar (marcador, situação): falhar não desfaz a nota, só vira aviso.
    def safely
      yield
      true
    rescue Olist::Client::Error => e
      Rails.logger.warn("Olist::SaleInvoice passo complementar: #{e.message}")
      false
    end

    # Cliente no Olist (23/12/2026): a busca por CPF/CNPJ do Olist só acha o documento com pontuação; procura com e sem.
    # Se o Olist responder 409 ("já existe") ao criar, reaproveita o contato existente que ele aponta. O cadastro do
    # contato existente não é sobrescrito. Contato inativo ou excluído no Olist: mensagem clara, sem criar outro.
    def contact_for(buyer)
      doc = buyer[:doc].to_s.gsub(/\D/, "")
      found = [ formatted_doc(doc), doc ].uniq.lazy.map { |d| Array(olist_client.contacts(cpfCnpj: d)["itens"]).first }.find(&:itself)
      return usable_contact!(found, doc) if found

      a = buyer[:address]
      olist_client.create_contact({
        nome: buyer[:name].to_s.truncate(120), tipoPessoa: doc.size == 14 ? "J" : "F", cpfCnpj: doc, situacao: "B",
        endereco: { endereco: a[:street], numero: a[:number], complemento: a[:complement], bairro: a[:district],
                    municipio: a[:city], cep: a[:cep], uf: a[:uf], pais: "Brasil" }.compact
      })["id"]
    rescue Olist::Client::Error => e
      existing = e.status.to_i == 409 && existing_contact_id(e.body)
      raise unless existing

      usable_contact!((olist_client.contact(existing) rescue { "id" => existing }), doc)
    end

    def formatted_doc(doc)
      case doc.size
      when 11 then "#{doc[0, 3]}.#{doc[3, 3]}.#{doc[6, 3]}-#{doc[9, 2]}"
      when 14 then "#{doc[0, 2]}.#{doc[2, 3]}.#{doc[5, 3]}/#{doc[8, 4]}-#{doc[12, 2]}"
      else doc
      end
    end

    # 409 do Olist: {"detalhes": [{"campo": "idContatoExistente", "mensagem": "898160957"}]}
    def existing_contact_id(body)
      data = body.is_a?(Hash) ? body : (JSON.parse(body.to_s) rescue nil)
      item = Array(data&.dig("detalhes")).find { |d| d["campo"] == "idContatoExistente" }
      id = item && item["mensagem"].to_s[/\d+/]
      id&.to_i
    end

    CONTACT_UNUSABLE = { "I" => "inativo", "E" => "excluído" }.freeze

    def usable_contact!(contact, doc)
      if (state = CONTACT_UNUSABLE[contact["situacao"].to_s])
        kind = doc.size == 14 ? "CNPJ" : "CPF"
        raise ContactUnusable, "O cliente deste #{kind} já está cadastrado no Olist como #{state} (contato nº #{contact['id']}). " \
                               "Reative o contato no Olist e emita a nota de novo."
      end
      contact["id"]
    end

    def order_body(cart, preview, contact_id, nature)
      order = cart.first
      products = OlistProduct.where(company_id: @company.id, sku: preview[:items].map { |i| i[:sku] }).where.not(status: "E").index_by(&:sku)
      sale = if cart.size > 1
        "carrinho #{order.pack_id} (vendas #{cart.map(&:order_id).join(', ')})"
      else
        "##{order.order_id}"
      end
      {
        data: Date.current.iso8601, idContato: contact_id, numeroOrdemCompra: (cart.size > 1 ? order.pack_id : order.order_id).to_s,
        observacoes: "Saída de estoque — venda #{order.ml_account.nickname} #{sale}",
        naturezaOperacao: nature && { id: nature[:id] },
        itens: preview[:items].map do |i|
          { produto: { id: products[i[:sku]].olist_id.to_i }, quantidade: i[:quantity], valorUnitario: i[:unit],
            infoAdicional: i[:title].to_s.truncate(100).presence }.compact
        end
      }.compact
    end

    def result(order, ok, message, record = nil, order_ids = [ order.order_id ])
      { order_id: order.order_id, order_ids: order_ids, ok: ok, message: message, invoice: record&.summary }
    end

    def ml_client(account)
      return @ml_client if @ml_client

      @ml_clients[account.id] ||= begin
        Ml::OAuth.refresh!(account)
        Ml::Client.new(access_token: account.access_token)
      end
    end

    def olist_client
      @olist_client ||= begin
        conn = @company.olist_connection
        raise Olist::Client::Error.new(status: nil, path: "/", body: "a empresa não tem ERP conectado") unless conn

        Olist::Client.new(conn)
      end
    end
  end
end
