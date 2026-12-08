# Painel do administrador do Lunna (/api/admin/*): só usuários com `platform_admin` (rake platform:admin[email]).
# Exceção consciente à regra "tudo escopado por Current.company": aqui se veem os CLIENTES (empresas, usuário
# principal, assinatura), nunca os dados de negócio deles (vendas, anúncios, custos).
module Admin
  class BaseController < ApplicationController
    before_action :require_platform_admin!

    private

    def require_platform_admin!
      return if Current.user&.platform_admin?

      render_errors([ "sem permissão" ], status: :forbidden)
    end
  end
end
