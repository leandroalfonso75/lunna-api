# POST /api/items/:item_id/replicate?account_id=<conta de origem> {target_account_id}
# "Replicar para outra conta" (14/12/2026): monta no Lunna o rascunho do Anunciar para a conta de destino a partir do
# anúncio da conta de origem (fotos guardadas no produto). Nada vai ao Mercado Livre aqui: publicar é no Anunciar.
class ItemReplicationsController < ApplicationController
  include CurrentAccount

  def create
    target = Current.company.ml_accounts.find_by(id: params[:target_account_id])
    return render_errors([ "Escolha a conta de destino." ], status: :unprocessable_content) unless target

    r = Catalog::Publishing::Replicate.call(Current.company, item_id: params[:item_id], source: Current.account, target: target, user: Current.user)
    render json: { product_id: r.product.id, publication_id: r.publication.id, photos_imported: r.photos_imported, warnings: r.warnings,
                   target: { id: target.id, nickname: target.nickname } }, status: :created
  rescue Catalog::Publishing::Replicate::Error => e
    render_errors([ e.message ], status: :unprocessable_content)
  rescue Ml::Client::Error, Ml::OAuth::Error => e
    render_errors([ "O Mercado Livre não respondeu ao ler o anúncio de origem (#{e.class.name.demodulize}). Tente de novo." ], status: :bad_gateway)
  end
end
