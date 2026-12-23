# Quantas contas do Mercado Livre a empresa pode conectar (23/12/2026, decisão do dono): vem do plano da assinatura
# (também no teste). Cortesia, assinatura sem plano ou plano sem limite = sem limite. Contas já conectadas nunca são
# desligadas: o limite só vale para conectar uma conta nova.
module Billing
  module AccountLimit
    module_function

    def limit(company)
      sub = company.subscription
      return nil if sub.nil? || sub.status == "courtesy" || sub.plan.nil?

      sub.plan.ml_accounts_limit
    end

    def used(company) = MlAccount.where(company_id: company.id).count

    # mensagem de bloqueio, ou nil se pode conectar
    def blocked_message(company)
      lim = limit(company)
      return nil if lim.nil? || used(company) < lim

      plan = company.subscription.plan.name
      "O plano #{plan} permite #{lim == 1 ? '1 conta' : "até #{lim} contas"} do Mercado Livre e você já usa #{lim == 1 ? 'a sua' : "as #{lim}"}. " \
        "Para conectar outra conta, mude de plano em Assinatura ou fale com o Lunna."
    end
  end
end
