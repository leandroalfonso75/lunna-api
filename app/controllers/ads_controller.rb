# GET /api/ads?account_id= → resumo, série diária e campanhas de Product Ads (últimos 3 meses).
# GET /api/ads/items?account_id= → anúncios em campanha, com filtros, ordenação e paginação.
# GET /api/ads/campaigns/:id/weekly?account_id= → evolução semanal da campanha (4 semanas de 7 dias até hoje).
# GET /api/ads/analysis?account_id= → análise e fila de decisões (regras em docs/secoes/ads.md).
# POST /api/ads/sync?account_id= (admin) → lê de novo as campanhas e métricas do Mercado Livre.
class AdsController < ApplicationController
  include CurrentAccount
  allow_all_accounts only: %i[index weekly] # "Todas as contas" nas seções gerais (15/12/2026)

  # Alterar: permissão "ver e alterar" da seção (SectionAuthorization, desde 08/12/2026).

  def index
    render json: Painel::AdsQuery.call(Current.account, params)
  end

  def items
    render json: Painel::AdsQuery.items(Current.account, params)
  end

  # Evolução semanal de uma campanha, lida só quando a campanha é aberta na tela. Em "Todas as contas" usa a conta
  # dona da campanha.
  def weekly
    account = Current.account
    account = account.accounts.find { |a| a.ml_ad_campaigns.exists?(campaign_id: params[:id]) } if account.is_a?(AccountGroup)
    result = account && Painel::AdsWeekly.call(account, params[:id])
    return render_errors([ "Campanha não encontrada." ], status: :not_found) unless result

    render json: result
  end

  # Aba Análise: saúde da conta, famílias com sinais, leilão por campanha e a fila de decisões (só recomenda).
  def analysis
    render json: Painel::AdsAnalysis.call(Current.account, max_actions: params.fetch(:max_actions, Painel::AdsAnalysis::MAX_ACTIONS))
  end

  # Diagnóstico de uma família (?family=) ou campanha (?campaign_id=): veredito, evidência, descartados, o que fazer.
  def diagnosis
    result = Painel::AdsDiagnosis.call(Current.account, family: params[:family], campaign_id: params[:campaign_id])
    return render_errors([ "Família ou campanha não encontrada." ], status: :not_found) unless result

    render json: result
  end

  # Marca um item da fila como feito ou ignorado (guarda o "antes"); a análise mostra o "depois" 7 dias depois.
  def decide
    decision = Painel::AdsAnalysis.decide(Current.account, params.permit(:key, :signal, :status, :parent_id).to_h.symbolize_keys, user: Current.user)
    return render_errors([ "Essa sugestão mudou desde que a tela foi aberta (nova leitura dos dados ou outra decisão). A análise foi atualizada." ], status: :not_found) unless decision

    render json: Painel::AdsAnalysis.decision_payload(decision), status: :created
  end

  # Histórico de Ações: op=aguardar (revisão em mais 7 dias) ou op=arquivar (sai do histórico).
  def review
    decision = Current.account.ml_ad_decisions.in_history.find(params[:id])
    case params[:op].to_s
    when "aguardar" then decision.add_follow_up!(type: "aguardar", user: Current.user&.name)
    when "arquivar" then decision.update!(archived_at: Time.current)
    else return render_errors([ "Operação inválida." ], status: :unprocessable_entity)
    end
    render json: Painel::AdsAnalysis.decision_payload(decision)
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Ação não encontrada no histórico." ], status: :not_found)
  end

  def undecide
    Current.account.ml_ad_decisions.find(params[:id]).destroy!
    head :no_content
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Decisão não encontrada." ], status: :not_found)
  end

  def sync
    Ml::AdsSyncJob.perform_later(Current.account.id)
    render json: { queued: true }, status: :accepted
  end
end
