# Curva ABC > Fotos: gerar imagens do anúncio pela OpenRouter, aprovar e publicar no anúncio do Mercado Livre.
# GET   /api/items/:item_id/photos?account_id=        → fotos atuais do anúncio + pedidos recentes (sem os bytes)
# POST  /api/items/:item_id/photos?account_id=        → novo pedido (admin; count, instructions, reference_urls[], uploads[])
# GET   /api/photo_images/:id?account_id=             → a imagem (bytes)
# PATCH /api/photo_images/:id?account_id=             → aprovar/reprovar (admin; approved)
# DELETE /api/photo_images/:id?account_id=            → reprovar e tirar da tela (admin); o custo segue no pedido
# POST  /api/photo_jobs/:id/publish?account_id=       → publica as aprovadas no ML (admin; confirm: true)
# POST  /api/photo_jobs/:id/add_photo?account_id=     → gera mais uma imagem no mesmo pedido (admin; até 10)
class PhotoJobsController < ApplicationController
  include CurrentAccount

  # Alterar: permissão "ver e alterar" da seção (SectionAuthorization, desde 08/12/2026).

  MAX_UPLOAD_BYTES = 8.megabytes

  def index
    pictures = begin
      client.item_pictures(params[:item_id]).map { |p| { id: p["id"], url: p["secure_url"] || p["url"] } }
    rescue Ml::Client::Error, Ml::OAuth::Error
      []
    end
    jobs = Current.account.ml_photo_jobs.where(item_id: params[:item_id]).includes(:photos).order(created_at: :desc).limit(5)
    info = (client.item_info(params[:item_id]) rescue {})
    alternatives = info["catalog_listing"] ? (Ml::PicturePublisher.alternatives(client, Current.account.seller_id, params[:item_id]) rescue []) : []
    render json: { pictures: pictures, jobs: jobs.map { |j| job_json(j) }, ai_configured: Ai::Platform.configured?,
                   catalog_listing: info["catalog_listing"] == true, alternatives: alternatives }
  end

  def create
    return render_no_image_credits unless image_credits?

    job = Current.account.ml_photo_jobs.new(
      item_id: params[:item_id], user: Current.user, count: params[:count].to_i, instructions: params[:instructions].to_s.strip.presence,
      reference_urls: Array(params[:reference_urls]).map(&:to_s).select { |u| u.start_with?("https://", "http://") },
      model: Ai::Platform.image_model
    )
    uploads = Array(params[:uploads]).map(&:to_s)
    MlPhotoJob.transaction do
      job.save!
      uploads.each_with_index do |data_url, i|
        m = data_url.match(%r{\Adata:(image/(?:png|jpeg|webp));base64,(.+)\z}m)
        raise ArgumentError, "Anexo #{i + 1}: envie uma imagem PNG, JPG ou WEBP." unless m

        bytes = Base64.decode64(m[2])
        raise ArgumentError, "Anexo #{i + 1}: imagem maior que 8 MB." if bytes.bytesize > MAX_UPLOAD_BYTES

        job.photos.create!(kind: "referencia", position: i, mime: m[1], data: bytes)
      end
    end
    Ai::PhotoGenerationJob.perform_later(job.id)
    render json: job_json(job.reload), status: :created
  rescue ActiveRecord::RecordInvalid => e
    render_errors(e.record.errors.full_messages, status: :unprocessable_content)
  rescue ArgumentError => e
    render_errors([ e.message ], status: :unprocessable_content)
  end

  def image
    photo = photo_scope.find(params[:id])
    send_data photo.data, type: photo.mime, disposition: "inline"
  rescue ActiveRecord::RecordNotFound
    head :not_found
  end

  # Baixar todas as imagens geradas do pedido num .zip (14/12/2026); as excluídas ficam de fora.
  def download
    job = Current.account.ml_photo_jobs.find(params[:id])
    photos = job.photos.where(kind: "gerada", rejected_at: nil).order(:position).to_a
    return render_errors([ "Nenhuma imagem gerada para baixar." ], status: :not_found) if photos.empty?

    entries = photos.each_with_index.map { |p, i| [ "#{job.item_id}-ia-#{i + 1}.#{p.mime.to_s.split('/').last.sub('jpeg', 'jpg')}", p.data ] }
    send_data Files::SimpleZip.build(entries), type: "application/zip", disposition: "attachment", filename: "#{job.item_id}-imagens-ia.zip"
  rescue ActiveRecord::RecordNotFound
    head :not_found
  end

  def approve
    photo = photo_scope.find(params[:id])
    photo.update!(approved: ActiveModel::Type::Boolean.new.cast(params[:approved]))
    render json: { id: photo.id, approved: photo.approved }
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Imagem não encontrada." ], status: :not_found)
  end

  # "Adicionar foto" (pedido do usuário em 25/11/2026): mais uma imagem no mesmo pedido, com as mesmas referências e
  # instruções e a próxima cena da lista. Reprovadas contam no limite (já foram geradas e pagas).
  def add_photo
    return render_no_image_credits unless image_credits?

    job = Current.account.ml_photo_jobs.find(params[:id])
    return render_errors([ "As fotos ainda estão sendo geradas." ], status: :unprocessable_content) if job.status == "gerando"
    return render_errors([ "Este pedido já foi publicado; faça um novo pedido." ], status: :unprocessable_content) if job.status == "publicado"
    if job.count >= MlPhotoJob::MAX_TOTAL
      return render_errors([ "Limite de #{MlPhotoJob::MAX_TOTAL} imagens por pedido; faça um novo pedido." ], status: :unprocessable_content)
    end
    return render_errors([ Ai::PhotoGenerator::CONFIG_ERROR ], status: :unprocessable_content) unless Ai::Platform.configured?

    job.update!(count: [ job.count, job.generated.size ].max + 1, status: "gerando", error: nil)
    Ai::PhotoGenerationJob.perform_later(job.id)
    render json: job_json(job.reload)
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Pedido não encontrado." ], status: :not_found)
  end

  # "Excluir e gerar nova" (14/12/2026): tira esta imagem e pede outra no mesmo pedido, que foge da proposta dela
  def replace
    return render_no_image_credits unless image_credits?

    photo = photo_scope.where(kind: "gerada").find(params[:id])
    job = photo.ml_photo_job
    return render_errors([ "Esta imagem já foi publicada no Mercado Livre." ], status: :unprocessable_content) if photo.ml_picture_id.present? && job.status == "publicado"
    return render_errors([ "As fotos ainda estão sendo geradas." ], status: :unprocessable_content) if job.status == "gerando"
    return render_errors([ Ai::PhotoGenerator::CONFIG_ERROR ], status: :unprocessable_content) unless Ai::Platform.configured?

    photo.update!(approved: false, rejected_at: photo.rejected_at || Time.current)
    # orientação do usuário para a nova imagem (14/12/2026): entra no pedido do vendedor das próximas imagens deste pedido
    note = params[:note].to_s.squish.first(500).presence
    instructions = [ job.instructions, note && "Na troca de uma imagem: #{note}" ].compact_blank.join("\n").first(2000).presence
    job.update!(count: [ job.count, job.generated.size ].max + 1, status: "gerando", error: nil, instructions: instructions)
    Ai::PhotoGenerationJob.perform_later(job.id)
    render json: job_json(job.reload)
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Imagem não encontrada." ], status: :not_found)
  end

  # Reprovar (pedido do usuário em 25/11/2026): a imagem some da tela e não é publicada; a geração já foi paga, então ela
  # continua no pedido e o custo segue no total. Imagem já publicada no ML não pode ser reprovada.
  def reject
    photo = photo_scope.where(kind: "gerada").find(params[:id])
    if photo.ml_picture_id.present? && photo.ml_photo_job.status == "publicado"
      return render_errors([ "Esta imagem já foi publicada no Mercado Livre." ], status: :unprocessable_content)
    end

    photo.update!(approved: false, rejected_at: photo.rejected_at || Time.current)
    render json: { id: photo.id, rejected: true }
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Imagem não encontrada." ], status: :not_found)
  end

  # Confere se uma foto serve de capa no Mercado Livre (fundo branco, sem texto, produto inteiro...) pela IA de visão.
  # ref: "ml:<id>" (foto atual do anúncio) ou "new:<id>" (imagem gerada). Não publica nada.
  def check_cover
    job = Current.account.ml_photo_jobs.find(params[:id])
    ref = params[:ref].to_s
    url =
      if ref.start_with?("new:")
        photo_scope.find(ref.delete_prefix("new:")).data_url
      else
        pic = client.item_pictures(params[:item_id].presence || job.item_id).find { |p| p["id"] == ref.delete_prefix("ml:") }
        pic && (pic["secure_url"] || pic["url"])
      end
    return render_errors([ "Foto não encontrada." ], status: :not_found) unless url

    render json: Ai::CoverCheck.call(Current.account.company, url)
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Foto não encontrada." ], status: :not_found)
  rescue Ai::CoverCheck::Error => e
    render_errors([ e.message ], status: :unprocessable_content)
  end

  def publish
    unless ActiveModel::Type::Boolean.new.cast(params[:confirm]) == true
      return render_errors([ "Confirmação obrigatória: envie confirm=true para publicar no Mercado Livre." ], status: :unprocessable_content)
    end

    job = Current.account.ml_photo_jobs.find(params[:id])
    result = Ml::PicturePublisher.call(job, client: client, target_item_id: params[:target_item_id], seller_id: Current.account.seller_id,
                                       order: params[:order], remove: params[:remove])
    render json: { ok: result.ok, message: result.message, errors: (result.ok ? nil : [ result.message ]), published: result.published,
                   alternatives: result.alternatives || [], job: job_json(job.reload) },
           status: result.ok ? :ok : :unprocessable_content
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Pedido não encontrado." ], status: :not_found)
  rescue Ml::OAuth::Error
    render_errors([ "A conta do Mercado Livre precisa ser autorizada de novo." ], status: :unprocessable_content)
  end

  private

  def client
    @client ||= begin
      Ml::OAuth.refresh!(Current.account)
      Ml::Client.new(access_token: Current.account.access_token)
    end
  end

  def photo_scope = MlGeneratedPhoto.joins(:ml_photo_job).where(ml_photo_jobs: { ml_account_id: Current.account.id })

  def job_json(job)
    unless defined?(@usd_brl)
      @fx = Fx::UsdBrl.info
      @usd_brl = @fx&.dig(:rate)
    end
    brl = ->(usd) { usd && @usd_brl ? (usd.to_f * @usd_brl).round(2) : nil }
    cost = job.photos.sum { |p| p.cost_usd.to_f }.round(4)
    {
      id: job.id, item_id: job.item_id, status: job.status, count: job.count, instructions: job.instructions,
      error: job.error, publish_error: job.publish_error, published_at: job.published_at, published_item_id: job.published_item_id,
      created_at: job.created_at,
      model: job.model, reference_urls: job.reference_urls,
      # custo em US$ (OpenRouter) e em R$ pela cotação do dia (usd_brl; nil se a cotação não veio). Reprovadas contam.
      cost_usd: cost, cost_brl: brl.(cost), usd_brl: @usd_brl, usd_brl_date: @fx&.dig(:date), usd_brl_source: @fx&.dig(:source),
      photos: job.photos.map do |p|
        { id: p.id, kind: p.kind, position: p.position, approved: p.approved, rejected: p.rejected_at.present?, ml_picture_id: p.ml_picture_id,
          cost_usd: p.cost_usd&.to_f, cost_brl: brl.(p.cost_usd), model: p.model }
      end
    }
  end
end
