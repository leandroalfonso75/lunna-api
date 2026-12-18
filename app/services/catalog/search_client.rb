# Cliente do Mercado Livre para leituras que não são de uma conta específica (categorias, buscas em alta): usa a primeira
# conta conectada da empresa; nil quando não há nenhuma ou o ML não renova o acesso.
module Catalog
  module SearchClient
    module_function

    def for(company)
      account = company.ml_accounts.order(:created_at).find { |a| a.access_token.present? }
      return nil unless account

      Ml::OAuth.refresh!(account)
      Ml::Client.new(access_token: account.access_token)
    rescue StandardError => e
      Rails.logger.warn("Catalog::SearchClient: #{e.class}")
      nil
    end
  end
end
