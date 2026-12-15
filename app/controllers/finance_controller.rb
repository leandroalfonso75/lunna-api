# Seção Financeiro: demonstrativo de resultado do período com comparativo do período anterior, indicadores, gráficos,
# extrato do ML e conciliação. Mesmos filtros de Vendas (period|month|from/to, logistic, shipping, q) e basis=lunna|extrato.
# GET /api/finance?account_id=...
class FinanceController < ApplicationController
  include CurrentAccount
  allow_all_accounts only: %i[show repasses] # "Todas as contas" nas seções gerais (15/12/2026)

  def show
    render json: Painel::FinanceQuery.call(Current.account, params)
  end

  # GET /api/finance/repasses: conciliação com o Mercado Pago (previsto x faturado x pagamento x crédito na conta)
  def repasses
    render json: Painel::FinanceQuery.repasses(Current.account, params)
  end
end
