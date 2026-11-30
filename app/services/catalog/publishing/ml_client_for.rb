module Catalog
  module Publishing
    # cliente do ML da conta escolhida na publicação, com o token renovado (nil sem conta)
    module MlClientFor
      module_function

      def call(pub)
        account = pub.company.ml_accounts.find_by(id: pub.data["account_id"]) || pub.company.ml_accounts.first
        return nil unless account

        Ml::OAuth.refresh!(account)
        Ml::Client.new(access_token: account.reload.access_token)
      end
    end
  end
end
