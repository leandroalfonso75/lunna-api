# Configurações › ERP: os ERPs que a empresa pode conectar e a situação de cada conexão.
#   GET /api/erp → { providers: [...] } (logado)
# Conectar, atualizar e desconectar o Olist seguem em /api/olist (OlistController).
class ErpController < ApplicationController
  def index
    render json: { providers: Erp::Providers.for(Current.company) }
  end
end
