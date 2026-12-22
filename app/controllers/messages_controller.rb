# Seção Mensagens (pedido do usuário em 08/11/2026): conversas de pós-venda do Mercado Livre (só mensagens; as
# reclamações ficam na seção Reclamações) e resposta pelo Lunna. Respostas padrão: /api/question_templates?kind=mensagem.
# GET  /api/messages?account_id=&view=aguardando|todas&q=&page=  → conversas + contadores
# POST /api/messages/:pack_id/send?account_id=                    → envia ao comprador (admin; text, confirm: true)
# POST /api/messages/:pack_id/suggest?account_id=                 → a IA sugere a resposta (não envia nada)
# POST /api/messages/:pack_id/attachments?account_id=             → guarda um anexo no ML (data, name) => { id, name }
# DELETE /api/messages/:pack_id?account_id=                        → exclui do Lunna (o ML não apaga mensagens; volta se
#                                                                     o comprador escrever de novo)
class MessagesController < ApplicationController
  include CurrentAccount

  PER_PAGE = 20
  # Anexos (21/12/2026): os tipos que o Mercado Livre recebe nas mensagens (o próprio ML recusa o resto) e o limite
  # que a tela mostra ao usuário
  ATTACHMENT_TYPES = { "image/jpeg" => "jpg", "image/png" => "png", "application/pdf" => "pdf" }.freeze
  ATTACHMENT_MAX_BYTES = 5.megabytes
  MAX_ATTACHMENTS = 5
  VIEWS = %w[aguardando todas].freeze

  # Alterar: permissão "ver e alterar" da seção (SectionAuthorization, desde 08/12/2026).

  rescue_from Ml::OAuth::Error do
    render_errors([ "A conta do Mercado Livre precisa ser autorizada de novo." ], status: :unprocessable_content)
  end

  def index
    view = VIEWS.include?(params[:view].to_s) ? params[:view].to_s : "aguardando"
    base = Current.account.ml_conversations.visible.where("messages_count > 0")
    scope = view == "aguardando" ? base.where(last_from: "buyer", status: "active") : base
    if (q = params[:q].to_s.strip).present?
      like = "%#{ActiveRecord::Base.sanitize_sql_like(q)}%"
      packs = Current.account.ml_orders.where("buyer_nickname ILIKE :l OR buyer_name ILIKE :l OR order_id::text = :q OR pack_id::text = :q", l: like, q: q)
        .pluck(:pack_id, :order_id).map { |p, o| p || o }
      scope = scope.where("ml_conversations.messages::text ILIKE :l OR ml_conversations.pack_id::text = :q OR ml_conversations.pack_id IN (:packs)",
                          l: like, q: q, packs: packs.presence || [ 0 ])
    end
    page = [ params[:page].to_i, 1 ].max
    total = scope.count
    rows = scope.order(Arel.sql("last_from = 'buyer' DESC, last_message_at DESC NULLS LAST")).offset((page - 1) * PER_PAGE).limit(PER_PAGE).to_a
    orders = orders_for(rows.map(&:pack_id))

    render json: {
      view: view, total: total, page: page, per_page: PER_PAGE,
      counts: { aguardando: base.where(last_from: "buyer", status: "active").count, todas: base.count },
      conversations: rows.map { |r| conversation_json(r, orders[r.pack_id] || []) }
    }
  end

  def send_message
    unless ActiveModel::Type::Boolean.new.cast(params[:confirm]) == true
      return render_errors([ "Confirmação obrigatória: envie confirm=true para enviar a mensagem no Mercado Livre." ], status: :unprocessable_content)
    end

    conv = Current.account.ml_conversations.find_by!(pack_id: params[:pack_id])
    text = params[:text].to_s.strip
    max = conv.seller_max_length.presence || 350
    return render_errors([ "Escreva a mensagem." ], status: :unprocessable_content) if text.blank?
    return render_errors([ "A mensagem pode ter no máximo #{max} caracteres (regra do Mercado Livre)." ], status: :unprocessable_content) if text.length > max
    unless conv.can_send?
      return render_errors([ "O Mercado Livre não deixa enviar mensagens nesta conversa (#{block_reason(conv)})." ], status: :unprocessable_content)
    end
    return render_errors([ "Comprador da conversa não identificado." ], status: :unprocessable_content) if conv.buyer_id.blank?

    files = Array(params[:attachments]).map { |a| a.respond_to?(:permit) ? a.permit(:id, :name).to_h : a.to_h }.select { |a| a["id"].present? }
    if files.size > MAX_ATTACHMENTS
      return render_errors([ "No máximo #{MAX_ATTACHMENTS} anexos por mensagem." ], status: :unprocessable_content)
    end

    names = files.map { |a| a["name"].presence || "anexo" }
    log = Current.account.ml_message_sends.create!(pack_id: conv.pack_id, user: Current.user, text: names.any? ? "#{text}\n[anexos: #{names.join(', ')}]" : text)
    to = conv.conversation_path.present? && conv.agent_id.present? ? conv.agent_id : conv.buyer_id
    client.send_pack_message(Current.account.seller_id, conv.pack_id, to, text, path: conv.conversation_path, attachments: files.map { |a| a["id"].to_s })
    log.update!(ok: true)
    Ml::Sync::Messages.refresh(client, Current.account, conv.pack_id)
    conv.reload
    render json: { ok: true, message: "Mensagem enviada ao comprador pelo Mercado Livre.",
                   conversation: conversation_json(conv, orders_for([ conv.pack_id ])[conv.pack_id] || []) }
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Conversa não encontrada." ], status: :not_found)
  rescue Ml::Client::Error => e
    log&.update!(ok: false, error: e.message.to_s.first(500))
    render_errors([ "O Mercado Livre recusou a mensagem: #{e.message.to_s.first(220)}" ], status: :unprocessable_content)
  end

  # Guarda o arquivo no ML e devolve o id, que vai junto da mensagem ao enviar (nada chega ao comprador antes disso).
  def upload_attachment
    conv = Current.account.ml_conversations.find_by!(pack_id: params[:pack_id])
    return render_errors([ "O Mercado Livre não deixa enviar mensagens nesta conversa." ], status: :unprocessable_content) unless conv.can_send?

    m = params[:data].to_s.match(%r{\Adata:([\w/+.-]+);base64,(.+)\z}m)
    ext = m && ATTACHMENT_TYPES[m[1]]
    return render_errors([ "Tipo de arquivo não aceito. Envie JPG, PNG ou PDF." ], status: :unprocessable_content) unless ext

    bytes = Base64.decode64(m[2])
    return render_errors([ "Arquivo maior que 5 MB." ], status: :unprocessable_content) if bytes.bytesize > ATTACHMENT_MAX_BYTES

    name = params[:name].to_s.strip.gsub(/[^\w.\- ]/, "_").first(80).presence || "anexo.#{ext}"
    name = "#{name}.#{ext}" unless name.downcase.end_with?(".#{ext}", (ext == "jpg" ? ".jpeg" : ".#{ext}"))
    res = client.upload_message_attachment(bytes, filename: name, mime: m[1])
    id = res["id"].presence || res["file_id"].presence
    return render_errors([ "O Mercado Livre não devolveu o anexo. Tente de novo." ], status: :unprocessable_content) if id.blank?

    render json: { id: id.to_s, name: name, size: bytes.bytesize }, status: :created
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Conversa não encontrada." ], status: :not_found)
  rescue Ml::Client::Error => e
    msg = case e.message
    when /invalid_extension|extension/i then "o tipo do arquivo não é aceito"
    when /invalid_size|size|too large/i then "o arquivo é grande demais"
    else e.message.to_s.split(" — ", 2).last.to_s.first(200)
    end
    render_errors([ "O Mercado Livre recusou o anexo: #{msg}." ], status: :unprocessable_content)
  end

  # A IA lê a conversa inteira (o que o comprador e a loja já escreveram), a venda, o envio e o produto, e sugere a
  # próxima mensagem. Não envia: o usuário revisa no campo e clica em Enviar.
  def suggest
    conv = Current.account.ml_conversations.find_by!(pack_id: params[:pack_id])
    seller = Current.account.seller_id.to_i
    orders = orders_for([ conv.pack_id ])[conv.pack_id] || []
    first = orders.min_by(&:date_created)
    who = ->(m) { m["from"].to_i == seller ? "Loja" : (m["from"].to_i == conv.buyer_id.to_i ? "Comprador" : "Mercado Livre") }
    messages = Array(conv.messages).sort_by { |m| m["date"].to_s }.map do |m|
      { who: who.(m), text: m["text"], date: m["date"], attachments: Array(m["attachments"]).map { |a| a["original_filename"] || a["filename"] } }
    end
    items = orders.flat_map(&:ml_order_items)
    order = first && [ "nº #{first.order_id}", "de #{first.date_created&.in_time_zone('America/Sao_Paulo')&.strftime('%d/%m/%Y')}",
                       "situação #{first.status}", "total R$ #{format('%.2f', orders.sum { |o| o.total_amount.to_f }).tr('.', ',')}",
                       "itens: #{items.map { |i| "#{i.quantity}× #{i.title} (SKU #{i.sku})" }.join('; ')}",
                       ("comprador #{first.buyer_name || first.buyer_nickname}" if first.buyer_name || first.buyer_nickname),
                       ("cidade #{[ first.buyer_city, first.buyer_state ].compact_blank.join('/')}" if first.buyer_city.present?),
                       ("tem reclamação aberta" if conv.claim_ids.present?) ].compact.join(", ")
    ship = first&.shipment.to_h
    shipment = ship.present? ? [ Painel::SalesQuery::SHIPMENT_STATUS.dig(ship["status"], 0) || ship["status"], ship["substatus"],
                                 ("rastreio #{ship['tracking_number']}" if ship["tracking_number"].present?),
                                 ("logística #{ship['logistic_type']}" if ship["logistic_type"].present?) ].compact_blank.join(", ") : nil
    product = product_info(items.first)
    tone = Current.account.ml_conversations.where.not(pack_id: conv.pack_id).order(last_message_at: :desc).limit(30)
                  .flat_map { |c| Array(c.messages).select { |m| m["from"].to_i == seller }.map { |m| m["text"].to_s.squish } }.compact_blank.first(6)
    result = Ai::MessageReplySuggestion.call(Current.account.company, messages: messages, order: order, shipment: shipment, product: product,
                                             tone: tone, limit: conv.seller_max_length.presence || 350)
    render json: result.merge(used: { messages: messages.size, tone: tone.size })
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Conversa não encontrada." ], status: :not_found)
  rescue Ai::JsonChat::Error, Ai::Platform::Unavailable => e
    render_errors([ e.message ], status: :unprocessable_content)
  end

  def destroy
    conv = Current.account.ml_conversations.find_by!(pack_id: params[:pack_id])
    conv.update!(hidden_at: Time.current)
    render json: { ok: true, message: "Conversa excluída do Lunna. Se o comprador escrever de novo, ela volta para a lista." }
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Conversa não encontrada." ], status: :not_found)
  end

  private

  # título, ficha técnica e um trecho da descrição do anúncio vendido (leitura no ML; sem resposta, só o título)
  def product_info(line)
    return nil unless line

    full = (client.item_full(line.item_id) rescue {})
    attrs = Array(full["attributes"]).filter_map { |a| "#{a['name']}: #{a['value_name']}" if a["value_name"].present? }.first(30).join("; ")
    desc = (client.item_description(line.item_id)["plain_text"] rescue nil)
    [ line.title, attrs.presence && "ficha: #{attrs}", desc.present? && "descrição: #{desc.squish.first(1500)}" ].compact_blank.join(" · ")
  end

  def block_reason(conv) = MlConversation::SUBSTATUS_LABELS[conv.substatus] || conv.substatus.presence || "conversa bloqueada"

  def orders_for(packs)
    return {} if packs.empty?

    orders = Current.account.ml_orders.where(pack_id: packs).or(Current.account.ml_orders.where(order_id: packs)).includes(:ml_order_items).to_a
    orders.group_by { |o| packs.include?(o.pack_id) ? o.pack_id : o.order_id }
  end

  def conversation_json(r, orders)
    seller = Current.account.seller_id.to_i
    first = orders.min_by(&:date_created)
    { pack_id: r.pack_id, buyer_id: r.buyer_id, status: r.status, status_label: MlConversation::STATUS_LABELS[r.status] || r.status,
      block_reason: r.can_send? ? nil : block_reason(r), can_send: r.can_send?, awaiting: r.awaiting_seller?,
      claim_ids: r.claim_ids, unread: r.unread_count, last_message_at: r.last_message_at, max_length: r.seller_max_length.presence || 350,
      buyer: first && { nickname: first.buyer_nickname, name: first.try(:buyer_name),
                        city: [ first.buyer_city, first.buyer_state ].compact_blank.join("/").presence || first.shipment.to_h.values_at("destination_city", "destination_state").compact_blank.join("/").presence },
      order: first && { order_id: first.order_id, date: first.date_created, status: first.status, total: orders.sum { |o| o.total_amount.to_f }.round(2),
                        items: orders.flat_map(&:ml_order_items).map { |i| { item_id: i.item_id, title: i.title, quantity: i.quantity } }.first(5) },
      messages: Array(r.messages).map { |m| { id: m["id"], mine: m["from"].to_i == seller, text: m["text"], date: m["date"], read: m["read"],
                                              from: m["from"].to_i == seller ? "voce" : (m["from"].to_i == r.buyer_id.to_i ? "comprador" : "mercado_livre"),
                                              moderation: m["moderation"], attachments: m["attachments"] } } }
  end

  def client
    @client ||= begin
      Ml::OAuth.refresh!(Current.account)
      Ml::Client.new(access_token: Current.account.access_token)
    end
  end
end
