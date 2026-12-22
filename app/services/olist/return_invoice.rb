module Olist
  # Nota fiscal de devolução pelo Olist (pedido do usuário em 22/12/2026), para devoluções de vendas Agência e Flex cuja
  # nota de venda saiu do Olist. Para cada devolução:
  #   1. acha a nota de venda no Olist pelo nº da venda no Mercado Livre (ou do carrinho) — API v3, só leitura;
  #   2. cria a nota de ENTRADA com finalidade devolução (4), a chave da nota de venda referenciada, os mesmos itens e
  #      valores da venda (só os itens desta venda) e a natureza de devolução usada nas notas de devolução do Olist — API
  #      v2 (a v3 não cria nota), com o token salvo em Configurações › ERP;
  #   3. confere o CFOP que o Olist pôs na nota: 1202 (comprador no mesmo estado da venda) ou 2202 (outro estado), pelo
  #      CFOP da nota de venda (5xxx → 1202, 6xxx → 2202). Diferente: para antes da SEFAZ e avisa;
  #   4. autoriza na SEFAZ (v3);
  #   5. estoque: "volta ao estoque" garante a entrada (lançar estoque da nota); "não volta (avariado)" estorna a entrada
  #      que o Olist lançou (estornar estoque da nota) — os comandos oficiais da API v3;
  #   6. grava a nota na reclamação: a devolução sai de "Sem nota de devolução" sozinha.
  # Cada passo fica guardado (ReturnInvoiceEmission): se um falhar, a nova tentativa continua de onde parou, sem criar
  # outra nota. Uma devolução não para as outras.
  class ReturnInvoice
    MAX = 50
    FINALIDADE_DEVOLUCAO = 4
    NATURE_FALLBACK = "Devolução de venda".freeze
    NATURE_CACHE = 6.hours
    SALE_CACHE = 30.minutes
    AUTHORIZED = [ 2, 6, 7, 8 ].freeze # situação da nota no Olist: emitida, autorizada, emitida DANFE, registrada
    CANCELLED = 3
    # Motivo da reclamação → sugestão de estoque: defeito ou dano = avariado (não volta); o resto volta para venda.
    DAMAGED_REASONS = %w[broken_item not_working_item missing_accessories].freeze
    # Situação da nota de venda (v3: GET /notas).
    SALE_STATUS = ErpInvoice::SEFAZ

    class Problem < StandardError; end

    def initialize(account, user: nil, olist_client: nil, api_v2: nil)
      @account = account
      @company = account.company
      @user = user
      @olist_client = olist_client
      @api_v2 = api_v2
    end

    # A devolução pode ter nota pelo Olist? Venda fora do Full, empresa com Olist conectado e token v2 salvo.
    def self.available?(company)
      conn = company&.olist_connection
      conn.present? && conn.api_v2_token.present?
    end

    def self.suggest_restock(reason_code)
      damaged = DAMAGED_REASONS.include?(reason_code.to_s)
      { restock: !damaged, why: damaged ? "defeito ou dano informado na reclamação" : "sem defeito informado na reclamação" }
    end

    def self.summaries(account, claim_ids)
      ReturnInvoiceEmission.where(ml_account_id: account.id, claim_id: claim_ids).order(:created_at)
        .group_by(&:claim_id).transform_values { |list| (list.find { |e| e.status == "emitida" } || list.last).summary }
    end

    # Conferência antes de emitir: nota de venda, itens, valores, CFOP, sugestão de estoque e o que impede.
    def preview(claim_ids)
      nature = nature_safe
      { nature: nature.slice(:id, :name, :source), claims: load_claims(claim_ids).map { |c, o| claim_preview(c, o) } }
    end

    # Cria as emissões (uma por devolução) e põe na fila. choices: [ { claim_id:, restock: true/false } ].
    # => [ { claim_id:, ok:, message:, emission: } ]
    def enqueue(choices)
      list = Array(choices).first(MAX)
      by_id = list.to_h { |ch| [ ch[:claim_id].to_i, ActiveModel::Type::Boolean.new.cast(ch[:restock]) != false ] }
      claims = load_claims(by_id.keys).to_h { |c, o| [ c.claim_id, [ c, o ] ] }
      by_id.map do |claim_id, restock|
        claim, order = claims[claim_id]
        next { claim_id: claim_id, ok: false, message: "Devolução não encontrada." } unless claim

        start(claim, order, restock)
      end
    end

    # Roda os passos de uma emissão (Olist::ReturnInvoiceJob).
    def run(emission)
      claim = @account.ml_claims.find_by(claim_id: emission.claim_id)
      order = claim && load_claims([ claim.claim_id ]).first&.last
      raise Problem, "devolução sem a venda no Lunna" unless claim && order

      steps(emission, claim, order)
    rescue Problem, Olist::ApiV2::Error, Olist::Client::Error => e
      emission.update!(status: "erro", error: e.message.truncate(500))
    rescue StandardError => e
      Rails.logger.error("Olist::ReturnInvoice #{emission.claim_id}: #{e.class}: #{e.message}")
      emission.update!(status: "erro", error: "Não foi possível emitir agora: #{e.message.truncate(300)}")
    end

    private

    # --- conferência ---

    def load_claims(claim_ids)
      ids = Array(claim_ids).map(&:to_i).uniq.first(MAX)
      claims = @account.ml_claims.where(claim_id: ids).to_a
      orders = Ml::Sync::ReturnInvoices.orders_for(@account, claims)
      claims.sort_by { |c| ids.index(c.claim_id) }.map { |c| [ c, orders[c.claim_id] ] }
    end

    def claim_preview(claim, order)
      base = { claim_id: claim.claim_id, order_id: order&.order_id, buyer: order && (order.buyer_name.presence || order.buyer_nickname),
               reason: Painel::ClaimContest::REASON_LABELS[claim.reason_name.to_s] || claim.reason_detail.presence || claim.reason_name,
               suggestion: self.class.suggest_restock(claim.reason_name), emission: self.class.summaries(@account, [ claim.claim_id ])[claim.claim_id] }
      problems = basic_problems(claim, order)
      return base.merge(problems: problems, ready: false) if problems.any?

      sale = sale_for(order)
      lines = lines_for(sale, order)
      problems.concat(sale_problems(sale, lines))
      base.merge(
        sale_invoice: sale.slice(:id, :number, :serie, :key, :status, :cancelled, :date),
        items: lines.map { |l| l.slice(:codigo, :descricao, :quantidade, :valor_unitario) },
        total: lines.sum { |l| l[:quantidade] * l[:valor_unitario] }.round(2),
        cfop: expected_cfop(sale), problems: problems, ready: problems.empty?
      )
    rescue Problem, Olist::Client::Error => e
      base.merge(problems: [ e.message.truncate(200) ], ready: false)
    end

    def basic_problems(claim, order)
      problems = []
      problems << "venda não está no Lunna" unless order
      problems << "venda do Full: a nota de devolução é emitida pelo Mercado Livre" if order&.shipment.to_h["logistic_type"] == "fulfillment"
      problems << "o produto ainda não voltou" unless claim.devolution.to_h["status"] == "delivered"
      problems << "já tem nota de devolução (#{claim.return_invoice['label']})" if claim.return_invoice.present?
      emission = ReturnInvoiceEmission.blocking.find_by(ml_account_id: @account.id, claim_id: claim.claim_id)
      problems << (emission.status == "emitida" ? "nota de devolução já emitida (nº #{emission.number})" : "emissão em andamento") if emission
      problems << "salve o token da API v2 do Olist em Configurações › ERP" unless self.class.available?(@company)
      problems
    end

    def sale_problems(sale, lines)
      problems = []
      problems << "a nota de venda nº #{sale[:number]} está cancelada no Olist" if sale[:cancelled]
      problems << "a nota de venda nº #{sale[:number]} ainda não foi autorizada (#{sale[:status]})" unless sale[:cancelled] || sale[:authorized]
      problems << "a nota de venda não tem chave de acesso" if sale[:key].blank?
      problems << "não achei os itens desta venda na nota de venda" if lines.empty?
      problems << "não sei o CFOP da nota de venda (esperado 5xxx ou 6xxx)" unless expected_cfop(sale)
      problems
    end

    # Nota de venda (saída) no Olist pelo nº do pedido no marketplace: o da venda ou, em carrinho, o do pacote.
    def sale_for(order)
      Rails.cache.fetch("olist-return-sale/#{@company.id}/#{order.order_id}", expires_in: SALE_CACHE) { read_sale(order) }
    end

    def read_sale(order)
      found = [ order.order_id, order.pack_id ].compact.uniq.flat_map do |n|
        Array(olist_client.invoices(tipo: "S", numeroPedidoEcommerce: n.to_s)["itens"])
      end.uniq { |n| n["id"] }
      raise Problem, "não achei a nota de venda no Olist (venda #{order.pack_id || order.order_id})" if found.empty?

      # a autorizada primeiro; sem ela, a mais recente (para avisar que está cancelada)
      pick = found.find { |n| AUTHORIZED.include?(n["situacao"].to_i) } || found.max_by { |n| n["id"].to_i }
      detail = olist_client.invoice(pick["id"])
      situacao = detail["situacao"].to_i
      { id: detail["id"], number: detail["numero"], serie: detail["serie"], key: detail["chaveAcesso"].presence, date: detail["dataEmissao"],
        status: SALE_STATUS[situacao] || situacao.to_s, cancelled: situacao == CANCELLED, authorized: AUTHORIZED.include?(situacao),
        contact_id: detail.dig("cliente", "id"), products: detail["valorProdutos"].to_f, discount: detail["valorDesconto"].to_f,
        items: Array(detail["itens"]).map { |i| i.slice("idProduto", "codigo", "descricao", "unidade", "quantidade", "valorUnitario", "ncm", "cfop") } }
    end

    # Itens da nota de venda que são desta venda. Venda sozinha: a nota é só dela, vão todos os itens (o SKU do anúncio
    # pode ser um kit, e a nota traz os componentes: 22/12/2026, "LS-SC13-BIV-DIF" = secador + difusor). Em carrinho, a
    # nota tem os itens das outras vendas também: vão os desta venda, pelo SKU ou, no kit, pelos SKUs dos componentes.
    def lines_for(sale, order)
      items = sale[:items]
      picked = order.pack_id.present? ? pick_from_pack(items, order) : items.map { |i| [ i, i["quantidade"].to_f ] }
      picked.map do |i, qty|
        { id_produto: i["idProduto"], codigo: i["codigo"], descricao: i["descricao"], unidade: i["unidade"].presence || "UN",
          quantidade: qty.to_f, valor_unitario: i["valorUnitario"].to_f.round(2), ncm: i["ncm"], cfop_venda: i["cfop"] }
      end
    end

    # => [ [item da nota, quantidade] ]
    def pick_from_pack(items, order)
      wanted = Hash.new(0.0)
      order.ml_order_items.each do |it|
        next if it.sku.blank?

        kit = OlistProduct.where(company_id: @company.id, sku: it.sku, kind: "K").where.not(status: "E").first
        if kit&.kit_components.present?
          ids = kit.kit_components.filter_map { |c| c["id"] }
          skus = OlistProduct.where(company_id: @company.id, olist_id: ids).pluck(:olist_id, :sku).to_h
          kit.kit_components.each do |c|
            sku = c["sku"].presence || skus[c["id"]]
            wanted[sku] += c["quantity"].to_f * it.quantity.to_i if sku
          end
        else
          wanted[it.sku] += it.quantity.to_i
        end
      end
      items.filter_map { |i| wanted.key?(i["codigo"]) ? [ i, [ wanted[i["codigo"]], i["quantidade"].to_f ].min ] : nil }
    end

    # 5xxx (dentro do estado) → 1202; 6xxx (outro estado) → 2202.
    def expected_cfop(sale)
      first = Array(sale[:items]).filter_map { |i| i["cfop"].to_s[0] }.first
      { "5" => "1202", "6" => "2202" }[first]
    end

    # --- emissão ---

    def start(claim, order, restock)
      emission = nil
      ReturnInvoiceEmission.transaction do
        claim.lock!
        if (done = ReturnInvoiceEmission.blocking.find_by(ml_account_id: @account.id, claim_id: claim.claim_id))
          msg = done.status == "emitida" ? "Esta devolução já tem nota emitida (nº #{done.number})." : "A emissão desta devolução já está em andamento."
          return { claim_id: claim.claim_id, ok: false, message: msg, emission: done.summary }
        end
        problems = basic_problems(claim, order)
        return { claim_id: claim.claim_id, ok: false, message: "Não dá para emitir: #{problems.join('; ')}." } if problems.any?

        emission = ReturnInvoiceEmission.where(ml_account_id: @account.id, claim_id: claim.claim_id, status: "erro").order(:created_at).last ||
                   ReturnInvoiceEmission.new(company: @company, ml_account: @account, claim_id: claim.claim_id, order_id: order.order_id)
        # a escolha de estoque só muda antes de a nota ir para a SEFAZ
        emission.restock = restock unless emission.authorized
        emission.update!(status: "processando", user: @user, error: nil)
      end
      Olist::ReturnInvoiceJob.perform_later(emission.id)
      { claim_id: claim.claim_id, ok: true, message: "Emitindo no Olist…", emission: emission.summary }
    end

    def steps(emission, claim, order)
      sale = read_sale(order)
      lines = lines_for(sale, order)
      problems = sale_problems(sale, lines)
      raise Problem, "Não dá para emitir: #{problems.join('; ')}." if problems.any? && emission.invoice_id.nil?

      cfop = expected_cfop(sale)
      nature = nature_safe
      emission.update!(sale_invoice_id: sale[:id], sale_number: sale[:number], sale_serie: sale[:serie], sale_key: sale[:key], cfop: cfop,
                       nature_id: nature[:id], nature_name: nature[:name],
                       items: lines.map { |l| l.slice(:codigo, :descricao, :quantidade, :valor_unitario) },
                       amount: lines.sum { |l| l[:quantidade] * l[:valor_unitario] }.round(2))

      unless emission.invoice_id
        created = api_v2.create_invoice(invoice_body(sale, lines, order, nature))
        emission.update!(invoice_id: created["id"], number: created["numero"].to_s.presence, serie: created["serie"].to_s.presence)
      end

      unless emission.authorized
        check_cfop!(emission, cfop)
        auth = olist_client.authorize_invoice(emission.invoice_id)
        situacao = auth["situacao"].to_i
        link = (olist_client.invoice_link(emission.invoice_id)["link"] rescue nil) || auth["linkAcesso"]
        emission.update!(sefaz_status: ErpInvoice::SEFAZ[situacao] || situacao.to_s, access_key: auth["chaveAcesso"].presence,
                         link: link.presence, authorized: AUTHORIZED.include?(situacao))
        raise Problem, "SEFAZ: #{emission.sefaz_status}. Confira a nota nº #{emission.number} no Olist." unless emission.authorized
      end

      stock_step(emission) if emission.stock_status.nil? || emission.stock_status == "erro"
      claim.update_columns(return_invoice: Ml::Sync::ReturnInvoices.build(emission.number, emission.serie, "olist", Date.current.iso8601, emission.access_key),
                           return_invoice_checked_at: Time.current)
      emission.update!(status: "emitida", error: emission.stock_status == "erro" ? emission.error : nil)
    end

    # O CFOP vem da natureza de operação do Olist: confere antes de mandar à SEFAZ.
    def check_cfop!(emission, expected)
      cfops = Array(olist_client.invoice(emission.invoice_id)["itens"]).filter_map { |i| i["cfop"].presence }.uniq
      return if expected.nil? || cfops.empty? || cfops == [ expected ]

      raise Problem, "A nota nº #{emission.number} saiu com CFOP #{cfops.join(', ')} (esperado #{expected}). Ela não foi enviada à SEFAZ: " \
                     "corrija o CFOP na nota no Olist (ou a regra da natureza \"#{emission.nature_name || NATURE_FALLBACK}\") e tente de novo."
    end

    def stock_step(emission)
      if emission.restock
        begin
          olist_client.launch_invoice_stock(emission.invoice_id)
        rescue Olist::Client::Error => e
          raise unless e.status == 400 # o Olist já lançou a entrada da nota: é o esperado

          nil
        end
        emission.update!(stock_status: "mantido")
      else
        begin
          olist_client.reverse_invoice_stock(emission.invoice_id)
          emission.update!(stock_status: "estornado")
        rescue Olist::Client::Error => e
          raise unless e.status == 400 # sem entrada lançada pela nota: não há o que estornar

          emission.update!(stock_status: "sem_lancamento")
        end
      end
    rescue Olist::Client::Error => e
      emission.update!(stock_status: "erro", error: "Nota emitida, mas o estoque não foi #{emission.restock ? 'lançado' : 'estornado'}: " \
                                                   "#{e.message.truncate(200)}. Confira no Olist.")
    end

    def invoice_body(sale, lines, order, nature)
      contact = sale[:contact_id] ? olist_client.contact(sale[:contact_id]) : {}
      addr = contact["endereco"].to_h
      total = lines.sum { |l| l[:quantidade] * l[:valor_unitario] }
      discount = sale[:products].positive? ? (sale[:discount] * total / sale[:products]).round(2) : 0
      {
        tipo: "E", finalidade: FINALIDADE_DEVOLUCAO, refNFe: sale[:key],
        data_emissao: Date.current.strftime("%d/%m/%Y"), frete_por_conta: "R",
        numero_pedido_ecommerce: (order.pack_id || order.order_id).to_s,
        obs: complementary_info(sale, order),
        cliente: {
          codigo: contact["codigo"].presence, nome: contact["nome"].to_s.truncate(50), tipo_pessoa: contact["tipoPessoa"].presence,
          cpf_cnpj: contact["cpfCnpj"].presence, ie: contact["inscricaoEstadual"].presence, endereco: addr["endereco"].presence,
          numero: addr["numero"].presence, complemento: addr["complemento"].presence, bairro: addr["bairro"].presence,
          cep: addr["cep"].presence, cidade: addr["municipio"].presence, uf: addr["uf"].presence, atualizar_cliente: "N"
        }.compact,
        itens: lines.map do |l|
          { item: { id_produto: l[:id_produto], codigo: l[:codigo], descricao: l[:descricao].to_s.truncate(120), unidade: l[:unidade],
                    quantidade: l[:quantidade], valor_unitario: l[:valor_unitario], tipo: "P", ncm: l[:ncm].presence }.compact }
        end,
        valor_desconto: discount.positive? ? discount : nil
      }.merge(nature[:id] ? { id_natureza_operacao: nature[:id] } : { natureza_operacao: nature[:name] }).compact
    end

    # Informações complementares (pedido do usuário em 22/12/2026): o mesmo texto que o Olist põe nas devoluções feitas à
    # mão (nº, data e chave da nota referenciada) mais o nº da venda no Mercado Livre. O texto enviado substitui o do Olist.
    def complementary_info(sale, order)
      date = (Date.parse(sale[:date].to_s).strftime("%d/%m/%Y") rescue sale[:date])
      [ "Número da NF-e referenciada: #{sale[:number].to_s.sub(/\A0+(?=\d)/, '')}",
        ("Data de emissão da NF-e referenciada: #{date}" if date.present?),
        "Chave de acesso da NF-e referenciada: #{sale[:key]}",
        "Venda no Mercado Livre nº #{order.order_id}" ].compact.join("<br />")
    end

    # Natureza de devolução: a das notas de devolução (finalidade 4) já feitas no Olist; sem nenhuma, "Devolução de venda".
    def nature_safe
      Rails.cache.fetch("olist-return-nature/#{@company.id}", expires_in: NATURE_CACHE) { read_nature }
    rescue Olist::Client::Error
      { id: nil, name: NATURE_FALLBACK, source: "padrão" }
    end

    def read_nature
      Array(olist_client.entry_notes(limit: 30, orderBy: "desc")["itens"]).first(30).each do |n|
        d = olist_client.invoice(n["id"])
        next unless d["finalidade"].to_i == FINALIDADE_DEVOLUCAO && d["idNaturezaOperacao"].to_i.positive?

        name = Array(d["itens"]).filter_map { |i| i["naturezaOperacao"].presence }.first || NATURE_FALLBACK
        return { id: d["idNaturezaOperacao"].to_i, name: name, source: "nota nº #{d['numero']}" }
      end
      { id: nil, name: NATURE_FALLBACK, source: "padrão" }
    end

    def olist_client
      @olist_client ||= begin
        conn = @company.olist_connection
        raise Problem, "a empresa não tem ERP conectado" unless conn

        Olist::Client.new(conn)
      end
    end

    def api_v2
      @api_v2 ||= Olist::ApiV2.new(@company.olist_connection&.api_v2_token)
    end
  end
end
