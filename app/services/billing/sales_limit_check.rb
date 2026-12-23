# Limite de vendas do plano (contrato, item 3.3; 23/12/2026): não bloqueia nada. Todo mês, conta as vendas do mês que
# fechou (pagas, de todas as contas da empresa; carrinho conta como uma venda) e guarda na assinatura quantos meses
# seguidos passaram do limite do plano. Com 2 meses seguidos, o cliente vê o aviso em Assinatura e o administrador do
# Lunna vê no Painel, para avisar a mudança de plano com 15 dias de antecedência. Cortesia não tem limite.
module Billing
  module SalesLimitCheck
    module_function

    def call(month = Time.current.in_time_zone("America/Sao_Paulo").prev_month.beginning_of_month.to_date)
      Subscription.includes(:plan, :company).where.not(status: %w[canceled courtesy]).find_each do |sub|
        next if sub.plan&.sales_limit.nil? || sub.sales_checked_month == month

        sales = sales_in(sub.company, month)
        over = sales > sub.plan.sales_limit
        sub.update!(sales_last_month: sales, sales_checked_month: month, sales_over_months: over ? sub.sales_over_months + 1 : 0)
      end
    end

    def sales_in(company, month)
      range = month.in_time_zone("America/Sao_Paulo").beginning_of_month..month.in_time_zone("America/Sao_Paulo").end_of_month
      MlOrder.where(ml_account_id: company.ml_accounts.select(:id), date_created: range).where.not(status: "cancelled")
             .distinct.count(Arel.sql("COALESCE(pack_id, order_id)"))
    end
  end
end
