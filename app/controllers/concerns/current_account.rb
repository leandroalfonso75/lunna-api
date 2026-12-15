# Resolve a conta do Mercado Livre das leituras do painel a partir de
# `?account_id=` — sempre dentro da empresa do usuário logado (conta de outra
# empresa ou inexistente → 404; sem o parâmetro → 422).
#
# `?account_id=all` (15/12/2026, seções gerais): "Todas as contas" (AccountGroup), só nas ações de leitura que o
# controller liberar com `allow_all_accounts only: [...]`; nas demais → 422 "Escolha uma conta".
module CurrentAccount
  extend ActiveSupport::Concern

  included do
    before_action :set_current_account
    class_attribute :all_accounts_actions, default: []
  end

  class_methods do
    def allow_all_accounts(only:)
      self.all_accounts_actions = Array(only).map(&:to_s)
    end
  end

  private

  def set_current_account
    if AccountGroup.all?(params[:account_id])
      return render_errors([ "Escolha uma conta para esta ação." ], status: :unprocessable_content) unless all_accounts_actions.include?(action_name)

      Current.account = AccountGroup.new(Current.company)
    else
      Current.account = Current.company.ml_accounts.find(params.require(:account_id))
    end
  end
end
