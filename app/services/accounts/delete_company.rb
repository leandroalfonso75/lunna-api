# Exclui a conta de uma empresa e TODOS os dados dela no Lunna, sem volta (pedido do usuário principal em
# Configurações › Empresa › Excluir conta). Apaga: usuários e sessões, contas do Mercado Livre e tudo o que veio delas
# (anúncios, vendas, Ads, promoções, reclamações, perguntas, mensagens, financeiro), conexão e produtos do ERP, produtos
# criados no Lunna e fotos, despesas, configurações e a assinatura. Nada é apagado no Mercado Livre nem no ERP.
# Fica só um registro mínimo em account_deletions (nome, documento, e-mail do usuário principal, data).
module Accounts
  class DeleteCompany
    class NotAllowed < StandardError; end

    def self.call(company, user:, password:, confirm_name:)
      new(company, user).call(password: password, confirm_name: confirm_name)
    end

    def initialize(company, user)
      @company = company
      @user = user
    end

    def call(password:, confirm_name:)
      check!(password, confirm_name)
      cancel_billing!

      Company.transaction do
        AccountDeletion.create!(
          company_id: @company.id, company_name: @company.name, document: @company.document, owner_email: @user.email,
          subscription_status: @company.subscription&.status, users_count: @company.users.count, deleted_at: Time.current
        )
        account_ids = @company.ml_accounts.pluck(:id)
        user_ids = @company.users.pluck(:id)
        # Tabelas cuja chave estrangeira não apaga em cascata: antes da empresa.
        MlCatalogCheck.where(ml_account_id: account_ids).delete_all
        MlAdDecision.where(ml_account_id: account_ids).or(MlAdDecision.where(user_id: user_ids)).delete_all
        CatalogImageGeneration.where(company_id: @company.id).or(CatalogImageGeneration.where(user_id: user_ids)).delete_all
        # O resto sai pela cascata do banco (empresa → contas do ML → dados; empresa → usuários → sessões; etc.).
        Company.where(id: @company.id).delete_all
      end
    end

    private

    # Cancela a cobrança no Asaas antes de apagar: se o Asaas não responder, a conta não é excluída (senão o cliente
    # seguiria sendo cobrado sem conta).
    def cancel_billing!
      Billing::Cancel.call(@company.subscription)
    rescue Asaas::Error
      raise NotAllowed, "Não foi possível cancelar a cobrança da assinatura agora. Tente de novo em alguns minutos."
    end

    def check!(password, confirm_name)
      raise NotAllowed, "Só o usuário principal da conta pode excluí-la." unless @company.owner_user_id == @user.id
      if @company.users.where(platform_admin: true).exists?
        raise NotAllowed, "Esta conta é usada pela administração do Lunna e não pode ser excluída por aqui."
      end
      raise NotAllowed, "O nome da empresa não confere." unless confirm_name.to_s.strip == @company.name.strip
      raise NotAllowed, "Senha incorreta." unless @user.authenticate(password.to_s)
    end
  end
end
