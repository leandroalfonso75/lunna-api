# Seção Reclamações (somente leitura do que foi importado do Mercado Livre; ver Painel::ClaimsQuery).
# GET /api/claims?account_id=&q=&page=&per_page= → lista, mais novas primeiro, com a venda ligada e o andamento da importação
# GET /api/claims/:id?account_id=               → uma reclamação com tudo o que o ML informou
# POST /api/claims/:id/reply?account_id=         → responde no ML (admin; receiver_role, message, confirm: true)
class ClaimsController < ApplicationController
  include CurrentAccount

  # Alterar: permissão "ver e alterar" da seção (SectionAuthorization, desde 08/12/2026).

  # Card Devoluções: expiradas, efetivadas sem custo, efetivadas com custos (itemizados) e em andamento, com totais.
  def returns
    render json: Painel::ReturnsQuery.call(Current.account, params)
  end

  # Assistente de contestação: as que afetam a reputação, no prazo de 60 dias, com grupo, provas e texto sugerido.
  def contests
    render json: Painel::ClaimContest.list(Current.account)
  end

  # POST /api/claims/:id/contest/ai → refaz a contestação com IA lendo o caso inteiro (17/11/2026). Não envia nada ao ML.
  def contest_ai
    Painel::ClaimContest.generate!(Current.account, params[:id].to_i)
    row = Painel::ClaimContest.list(Current.account)[:claims].find { |r| r[:claim_id] == params[:id].to_i }
    render json: { ok: true, claim: row }
  rescue Ai::JsonChat::Error, Faraday::Error => e
    render_errors([ e.message ], status: :unprocessable_content)
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Reclamação não encontrada." ], status: :not_found)
  end

  # Andamento da contestação (feita pelo vendedor no ML): status e o texto usado. Não envia nada ao ML.
  def contest
    claim = Current.account.ml_claims.find_by!(claim_id: params[:id].to_i)
    record = Current.account.ml_claim_contests.find_or_initialize_by(claim_id: claim.claim_id)
    record.assign_attributes(status: params[:status].presence || record.status, user: Current.user)
    record.text = params[:text] if params.key?(:text)
    record.contested_at ||= Time.current if record.status == "contestada"
    if record.save
      render json: { claim_id: claim.claim_id, status: record.status, contested_at: record.contested_at }
    else
      render_errors(record.errors.full_messages, status: :unprocessable_content)
    end
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Reclamação não encontrada." ], status: :not_found)
  end

  def index
    render json: Painel::ClaimsQuery.list(Current.account, params)
  end

  # "Ok, nota de retorno emitida" (pedido do usuário em 13/11/2026): a devolução sai de SEM NOTA até a próxima rodada de
  # conferência (a diária, Ml::ReturnInvoicesArchiveJob); a leitura de 5 em 5 minutos também confere logo. Achada a nota,
  # ela aparece; se não, volta para SEM NOTA. Não envia nada ao ML. DELETE desfaz.
  def declare_return_invoice
    claim = Current.account.ml_claims.find_by!(claim_id: params[:id].to_i)
    claim.update_columns(return_invoice_declared_at: Time.current, return_invoice_declared_by_id: Current.user&.id,
                         return_invoice_checked_at: nil)
    render json: { ok: true, declared_at: claim.return_invoice_declared_at }
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Reclamação não encontrada." ], status: :not_found)
  end

  # Clique em "emitir nota" (22/12/2026): o Lunna confere a nota dessa devolução 1, 3, 5 e 10 minutos depois
  # (Ml::ReturnInvoiceWatchJob); achada, ela sai de SEM NOTA sozinha. Só leitura no ML e no Olist.
  def watch_return_invoice
    claim = Current.account.ml_claims.find_by!(claim_id: params[:id].to_i)
    Ml::ReturnInvoiceWatchJob.start(Current.account, claim)
    render json: { ok: true, watch_at: claim.return_invoice_watch_at }
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Reclamação não encontrada." ], status: :not_found)
  end

  # Nota de devolução pelo Olist (22/12/2026), vendas Agência/Flex: conferência (nota de venda, itens, CFOP, sugestão de
  # estoque), emissão de uma ou várias (claims: [ { claim_id, restock } ], em fila) e o andamento delas.
  def olist_return_preview
    render json: olist_return_service.preview(claim_ids_param)
  end

  def olist_return_emit
    choices = Array(params[:claims]).map { |c| c.respond_to?(:permit) ? c.permit(:claim_id, :restock).to_h.symbolize_keys : c.to_h.symbolize_keys }
    return render_errors([ "Escolha as devoluções." ], status: :unprocessable_content) if choices.empty?

    render json: { results: olist_return_service.enqueue(choices) }
  end

  def olist_return_status
    render json: { emissions: Olist::ReturnInvoice.summaries(Current.account, claim_ids_param) }
  end

  def undeclare_return_invoice
    claim = Current.account.ml_claims.find_by!(claim_id: params[:id].to_i)
    claim.update_columns(return_invoice_declared_at: nil, return_invoice_declared_by_id: nil)
    head :no_content
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Reclamação não encontrada." ], status: :not_found)
  end

  # Resolver pelo Lunna (escrita no ML, não se desfaz): action = allow_return | refund | partial_refund | open_dispute,
  # percentage (reembolso parcial) e confirm=true.
  def resolve
    unless ActiveModel::Type::Boolean.new.cast(params[:confirm]) == true
      return render_errors([ "Confirmação obrigatória: envie confirm=true para agir na reclamação no Mercado Livre." ], status: :unprocessable_content)
    end

    result = Painel::ClaimAction.call(Current.account, params[:id].to_i, action: params[:action_name], user: Current.user, percentage: params[:percentage])
    if result.ok
      render json: { ok: true, message: result.message, claim: Painel::ClaimsQuery.detail(Current.account, params[:id].to_i) }, status: :created
    else
      # devolve a reclamação relida para a tela mostrar só as ações que o ML libera agora
      render json: { ok: false, errors: [ result.message ], claim: Painel::ClaimsQuery.detail(Current.account, params[:id].to_i) },
             status: result.record ? :bad_gateway : :unprocessable_content
    end
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Reclamação não encontrada." ], status: :not_found)
  end

  def partial_refund_offers
    claim = Current.account.ml_claims.find_by!(claim_id: params[:id].to_i)
    render json: Painel::ClaimAction.partial_offers(Current.account, claim.claim_id)
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Reclamação não encontrada." ], status: :not_found)
  rescue Ml::Client::Error => e
    render_errors([ "O Mercado Livre não informou os valores de reembolso parcial: #{e.message.truncate(120)}" ], status: :unprocessable_content)
  end

  # Antes de "Oferecer devolução": quanto o frete da devolução custa ao vendedor (aviso, como no ML). Só leitura.
  def return_cost
    claim = Current.account.ml_claims.find_by!(claim_id: params[:id].to_i)
    Ml::OAuth.refresh!(Current.account)
    data = Ml::Client.new(access_token: Current.account.reload.access_token).claim_return_cost(claim.claim_id)
    amount = data["amount"].to_f
    render json: { amount: amount, currency_id: data["currency_id"], free: amount.zero? }
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Reclamação não encontrada." ], status: :not_found)
  rescue Ml::Client::Error, Ml::OAuth::Error
    render_errors([ "O Mercado Livre não informou o custo do frete de devolução agora." ], status: :unprocessable_content)
  end

  # Escrita no Mercado Livre: exige confirm=true em cada envio.
  def reply
    unless ActiveModel::Type::Boolean.new.cast(params[:confirm]) == true
      return render_errors([ "Confirmação obrigatória: envie confirm=true para responder no Mercado Livre." ], status: :unprocessable_content)
    end

    result = Painel::ClaimReply.call(Current.account, params[:id].to_i, receiver: params[:receiver_role], text: params[:message], user: Current.user)
    if result.ok
      render json: { ok: true, message: result.message, claim: Painel::ClaimsQuery.detail(Current.account, params[:id].to_i) }, status: :created
    else
      render json: { ok: false, errors: [ result.message ] }, status: result.reply ? :bad_gateway : :unprocessable_content
    end
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Reclamação não encontrada." ], status: :not_found)
  end

  # POST /api/claims/:id/refresh → relê a reclamação no ML agora (ex.: respondida direto no painel do ML) e de novo em 10 s.
  def refresh
    claim = Ml::ClaimRefreshJob.refresh_now(Current.account, params[:id].to_i)
    return render_errors([ "Reclamação não encontrada." ], status: :not_found) unless claim

    Ml::ClaimRefreshJob.schedule(Current.account, claim.claim_id)
    # "Já respondi no Mercado Livre": sai de A atender na hora (volta se chegar mensagem nova do ML ou do comprador)
    claim.update_columns(attended_at: Time.current)
    render json: { ok: true, to_attend: Painel::ClaimsQuery.to_attend?(claim), claim: Painel::ClaimsQuery.detail(Current.account, claim.claim_id) }
  end

  # Relê a reclamação no ML (só leitura) e devolve as ações liberadas agora, antes de a tela abrir uma ação (01/12/2026).
  # Diferente de "refresh", não marca a reclamação como atendida.
  def actions
    claim = Ml::ClaimRefreshJob.refresh_now(Current.account, params[:id].to_i)
    return render_errors([ "Reclamação não encontrada." ], status: :not_found) unless claim

    render json: Painel::ClaimsQuery.detail(Current.account, claim.claim_id)
  end

  def show
    render json: Painel::ClaimsQuery.detail(Current.account, params[:id].to_i)
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Reclamação não encontrada." ], status: :not_found)
  end

  private

  def olist_return_service = Olist::ReturnInvoice.new(Current.account, user: Current.user)

  def claim_ids_param = Array(params[:claim_ids]).map(&:to_i).select(&:positive?)
end
