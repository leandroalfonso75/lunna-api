# Botão "Emitir DC-e" da seção Vendas (28/12/2026), conta CPF, aba Aprovado ("ver e alterar"). Ver Ml::Dce.
# POST /api/sales/content_declarations?account_id= order_ids[] → confere e agenda a emissão de cada envio (carrinho);
#   alguma venda não apta recusa tudo (422) com o motivo de cada uma.
# GET  /api/sales/content_declarations?account_id=&order_ids[]= → situação das emissões (a tela acompanha).
# GET  /api/sales/content_declarations/:id/file?key=&doctype=pdf|xml → arquivo da DC-e ou do CT-e, pelo ML.
class ContentDeclarationsController < ApplicationController
  include CurrentAccount
  allow_all_accounts only: %i[index create file] # "Todas as contas" em Vendas: cada venda vai pela sua conta

  def index
    render json: { emissions: service.status(ids) }
  end

  def create
    return render_errors([ "Escolha as vendas." ], status: :unprocessable_entity) if ids.empty?

    result = service.request(ids)
    render json: result.to_h, status: result.ok ? :ok : :unprocessable_entity
  end

  def file
    body, type, name = service.file(params[:id], params[:key], params[:doctype].presence || "pdf")
    send_data body, type: type.presence || "application/octet-stream", filename: name, disposition: "attachment"
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Arquivo não encontrado." ], status: :not_found)
  rescue Ml::Client::Error => e
    render_errors([ Ml::Dce.message_for(e) ], status: :bad_gateway)
  end

  private

  def ids = Array(params[:order_ids]).map(&:to_s).compact_blank

  def service
    accounts = Current.account.is_a?(AccountGroup) ? Current.account.accounts : [ Current.account ]
    Ml::Dce.new(accounts, user: Current.user)
  end
end
