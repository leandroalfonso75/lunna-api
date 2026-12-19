# "Anunciar / Publicar" (30/11/2026): publicação de um produto do Lunna num canal de venda (hoje o Mercado Livre).
# Escopo: Current.company. Ler: membros; mexer e publicar: admin. Nada vai ao ML antes do clique em Publicar com
# confirmação; antes disso o ML só é lido (categorias, campos da categoria, buscas, tarifas, validador /items/validate).
#   GET   /api/catalog_products/:id/publication?channel=   → rascunho do produto no canal (cria com o que o produto tem; peek=1 não cria)
#   POST  /api/catalog_products/:id/publication            → novo rascunho (depois de uma publicação concluída) (admin)
#   GET   /api/catalog_publications/:id                    → rascunho + conferência + andamento da publicação
#   PATCH /api/catalog_publications/:id                    → salva o rascunho (admin)
#   GET   /api/catalog_publications/:id/categories?q=      → categorias sugeridas pelo ML
#   POST  /api/catalog_publications/:id/category           → escolhe a categoria (guarda os campos dela) (admin)
#   POST  /api/catalog_publications/:id/titles             → "Sugerir títulos" (IA; only_empty) (admin)
#   GET   /api/catalog_publications/:id/sheet?quantity=    → "Baixar modelo de planilha de anúncios" (.xlsx)
#   POST  /api/catalog_publications/:id/sheet              → "Fazer upload da planilha de anúncios": prévia (não grava) (admin)
#   POST  /api/catalog_publications/:id/photo_order        → aplica a ordem das fotos de uma variação nas outras (IA casa as
#                                                            equivalentes; não grava: a tela revisa e o rascunho salva) (admin)
#   POST  /api/catalog_publications/:id/spec_fill          → ficha técnica do ML preenchida pela IA (force: true refaz; sem force,
#                                                            usa o que já foi feito para a categoria) (admin)
#   POST  /api/catalog_publications/:id/validate           → confere no validador do ML, sem criar nada (admin)
#   POST  /api/catalog_publications/:id/publish            → publica (admin; confirm: true; só sem pendências)
class CatalogPublicationsController < ApplicationController
  # Alterar: permissão "ver e alterar" da seção (SectionAuthorization, desde 08/12/2026).
  before_action :set_product, only: [ :for_product, :create ]
  before_action :set_publication, except: [ :for_product, :create ]

  rescue_from Ml::OAuth::Error do
    render_errors([ "A conta do Mercado Livre precisa ser autorizada de novo." ], status: :unprocessable_content)
  end

  def for_product
    channel = params[:channel].presence || "mercado_livre"
    return render_errors([ "Canal de venda desconhecido." ], status: :unprocessable_content) unless CatalogPublication::CHANNELS.key?(channel)

    pub = @product.publications.where(channel: channel).where.not(status: "publicado").order(:id).last
    pub ||= @product.publications.where(channel: channel).order(:id).last if params[:last] == "1"
    # peek=1: só os canais e o produto (tela de escolha do canal), sem criar o rascunho
    pub ||= new_draft(channel) if Current.user&.allows?("produtos", "edit") && params[:peek] != "1"
    return render json: { publication: nil, context: context_json(Catalog::Publishing::Context.new(@product), nil) } unless pub

    render json: payload(pub)
  end

  def create
    channel = params[:channel].presence || "mercado_livre"
    if @product.publications.where(channel: channel, status: %w[rascunho erro parcial publicando]).exists?
      return render_errors([ "Já há um rascunho de publicação deste produto neste canal." ], status: :unprocessable_content)
    end

    render json: payload(new_draft(channel)), status: :created
  end

  def show = render(json: payload(@pub))

  def update
    return locked unless @pub.editable?

    data = CatalogPublication.clean(params.to_unsafe_h["data"].to_h, @pub.catalog_product, @pub.data)
    @pub.update!(data: data, ml_account_id: data["account_id"].presence || @pub.ml_account_id)
    @pub.propagate_common! # o que é comum vale para as outras contas do grupo
    render json: payload(@pub)
  end

  def categories
    client = Catalog::Publishing::MlClientFor.call(@pub) or return no_account
    q = params[:q].presence || @pub.listings.first&.dig("title").presence || @pub.catalog_product.name
    render json: { categories: Catalog::Publishing::Category.suggest(client, q, product: @pub.catalog_product) }
  rescue Ml::Client::Error => e
    render_errors([ "Não foi possível consultar as categorias no Mercado Livre: #{e.message.first(160)}" ], status: :bad_gateway)
  end

  def category
    return locked unless @pub.editable?

    client = Catalog::Publishing::MlClientFor.call(@pub) or return no_account
    cat = Catalog::Publishing::Category.load(client, params[:category_id].to_s.strip)
    return render_errors([ "Esta categoria não aceita anúncios; escolha uma mais específica." ], status: :unprocessable_content) unless cat["listing_allowed"]

    data = @pub.data.merge("category" => cat)
    # eixos das variações: o campo do ML com o mesmo nome (ou o palpite) quando a categoria tem
    ids = cat["attributes"].map { |a| a["id"] }
    data["variation_attributes"] = Array(@pub.catalog_product.variation_axes).to_h do |axis|
      current = data.dig("variation_attributes", axis)
      by_name = cat["attributes"].find { |a| Catalog::Publishing::MlPayload.norm(a["name"]) == Catalog::Publishing::MlPayload.norm(axis) }&.dig("id")
      [ axis, ids.include?(current) ? current : (by_name || current) ]
    end.compact
    @pub.update!(data: data)
    fill_specs(force: false) # a ficha do ML é preenchida pela IA ao escolher a categoria
    render json: payload(@pub)
  rescue Ml::Client::NotFound
    render_errors([ "Categoria não encontrada no Mercado Livre." ], status: :unprocessable_content)
  rescue Ml::Client::Error => e
    render_errors([ "Não foi possível ler a categoria no Mercado Livre: #{e.message.first(160)}" ], status: :bad_gateway)
  end

  def titles
    return locked unless @pub.editable?

    result = Catalog::Publishing::Titles.call(@pub, user: Current.user, only_empty: ActiveModel::Type::Boolean.new.cast(params[:only_empty]) != false)
    render json: result
  rescue Catalog::Publishing::Titles::Error => e
    render_errors([ e.message ], status: :unprocessable_content)
  end

  def sheet
    ctx = Catalog::Publishing::Context.new(@pub.catalog_product, @pub)
    qty = params[:quantity].presence&.to_i&.clamp(1, CatalogPublication::MAX_LISTINGS)
    name = "anuncios-#{@pub.catalog_product.sku.presence || @pub.catalog_product.id}.xlsx".gsub(/[^\w.-]/, "-")
    send_data Catalog::Publishing::Sheet.template(@pub, ctx, quantity: qty), filename: name, disposition: "attachment",
              type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
  end

  def upload_sheet
    m = params[:data].to_s.match(/\Adata:[^;]*;base64,(.+)\z/m)
    return render_errors([ "Envie o arquivo .xlsx da planilha de anúncios." ], status: :unprocessable_content) unless m

    bytes = Base64.decode64(m[1])
    return render_errors([ "Planilha maior que 5 MB." ], status: :unprocessable_content) if bytes.bytesize > 5.megabytes

    render json: Catalog::Publishing::Sheet.parse(bytes, @pub, Catalog::Publishing::Context.new(@pub.catalog_product, @pub))
  end

  # Estoque informado na própria tela do Anunciar (14/12/2026): grava o estoque inicial do produto (ou da variação) do Lunna,
  # sem sair da tela; anúncio com estoque do ERP não muda por aqui (o Olist manda).
  def stock
    return locked unless @pub.editable?

    product = @pub.catalog_product
    ctx = Catalog::Publishing::Context.new(product, @pub)
    params.to_unsafe_h["stocks"].to_h.each do |key, value|
      next if ctx.stock_source_for(key) == "erp"

      qty = value.to_s.tr(",", ".").to_f
      return render_errors([ "Estoque não pode ser negativo." ], status: :unprocessable_content) if qty.negative?

      ledger = ctx.lunna_ledger
      if ledger != :erp && (ledger.nil? ? product.stock_unified : true)
        # estoque no Lunna (da conta do anúncio ou o único do produto): vira um balanço no razão certo (histórico e PEPS)
        Stock::Record.call(product, { kind: "B", quantity: qty, variation_key: key == CatalogPublication::SIMPLE_SLOT ? nil : key,
                                      ml_account_id: ledger, note: "Informado no Anunciar" }, user: Current.user)
        product.reload
      elsif key == CatalogPublication::SIMPLE_SLOT
        product.initial_stock = qty
      else
        product.variations = product.variations.map { |v| v["key"] == key ? v.merge("stock" => qty) : v }
      end
    end
    product.save!
    render json: payload(@pub.reload)
  rescue ActiveRecord::RecordInvalid => e
    render_errors(e.record.errors.full_messages, status: :unprocessable_content)
  rescue Stock::Record::Invalid => e
    render_errors([ e.message ], status: :unprocessable_content)
  end

  def validate
    return no_account unless @pub.ml_account

    client = Catalog::Publishing::MlClientFor.call(@pub) or return no_account
    render json: Catalog::Publishing::Validation.call(@pub, client)
  rescue Ml::Client::Error => e
    render_errors([ "Não foi possível conferir no Mercado Livre: #{Catalog::Publishing::MlErrors.from_error(e)}" ], status: :bad_gateway)
  end

  def spec_fill
    return locked unless @pub.editable?
    return render_errors([ "Escolha a categoria do Mercado Livre primeiro." ], status: :unprocessable_content) if @pub.data.dig("category", "id").blank?

    error = fill_specs(force: ActiveModel::Type::Boolean.new.cast(params[:force]) == true)
    return render_errors([ error ], status: :unprocessable_content) if error

    render json: payload(@pub)
  end

  def photo_order
    return locked unless @pub.editable?

    result = Catalog::Publishing::PhotoMatch.call(@pub, source: params[:source], order: params[:order], off: params[:off], user: Current.user)
    render json: { photos: result.photos, report: result.report, cost_usd: result.cost }
  end

  # Publicar em várias contas (14/12/2026). POST .../accounts {account_id}: rascunho desta mesma publicação para outra conta
  # (copia tudo; o que é da conta fica separado e editável lá). DELETE .../accounts: tira esta conta do grupo (apaga o rascunho).
  def add_account
    account = Current.company.ml_accounts.find_by(id: params[:account_id]) or return render_errors([ "Conta não encontrada." ], status: :unprocessable_content)
    if @pub.group.any? { |p| p.ml_account_id == account.id && p.status != "publicado" }
      return render_errors([ "Esta conta já está nesta publicação." ], status: :unprocessable_content)
    end

    group_id = @pub.group_id || SecureRandom.hex(6)
    @pub.update!(data: @pub.data.merge("group" => group_id)) unless @pub.group_id
    data = @pub.data.deep_dup.merge("account_id" => account.id, "group" => group_id).except("replicated_from")
    data["listings"] = Array(data["listings"]).map { |l| l.merge("key" => SecureRandom.hex(4)) }
    other = @pub.catalog_product.publications.create!(company: Current.company, channel: @pub.channel, data: data, ml_account_id: account.id,
                                                      created_by: Current.user)
    render json: payload(other), status: :created
  end

  def remove_account
    return locked unless @pub.editable? && @pub.status == "rascunho"
    return render_errors([ "Uma publicação precisa de ao menos uma conta." ], status: :unprocessable_content) if @pub.group.size < 2

    rest = @pub.group - [ @pub ]
    @pub.destroy!
    render json: payload(rest.first.reload)
  end

  # Publica em todas as contas do grupo que passam na conferência; cada conta tem o seu resultado (uma falha não
  # desfaz as outras).
  def publish_all
    unless ActiveModel::Type::Boolean.new.cast(params[:confirm]) == true
      return render_errors([ "Confirmação obrigatória: envie confirm=true para publicar no Mercado Livre." ], status: :unprocessable_content)
    end

    report = @pub.group.map do |p|
      nick = p.ml_account&.nickname
      next { id: p.id, account: nick, status: p.status, started: false, reason: "já publicado" } if p.status == "publicado"

      started = false
      reason = nil
      p.with_lock do
        if p.status == "publicando"
          reason = "já em andamento"
        else
          checks = Catalog::Publishing::Checks.call(p, Catalog::Publishing::Context.new(p.catalog_product, p))
          if checks.ok?
            p.update!(status: "publicando", published_by: Current.user, ml_account_id: p.data["account_id"])
            started = true
          else
            reason = "pendências: #{checks.pending.first(3).map { |c| c[:message] || c['message'] }.join('; ')}"
          end
        end
      end
      Catalog::PublishJob.perform_later(p.id) if started
      { id: p.id, account: nick, status: p.reload.status, started: started, reason: reason }
    end
    render json: { report: report, publication: payload(@pub.reload)[:publication] }, status: :accepted
  end

  def publish
    unless ActiveModel::Type::Boolean.new.cast(params[:confirm]) == true
      return render_errors([ "Confirmação obrigatória: envie confirm=true para publicar no Mercado Livre." ], status: :unprocessable_content)
    end

    @pub.with_lock do
      return render_errors([ "A publicação já está em andamento." ], status: :unprocessable_content) if @pub.status == "publicando"
      return render_errors([ "Esta publicação já foi concluída." ], status: :unprocessable_content) if @pub.status == "publicado"

      checks = Catalog::Publishing::Checks.call(@pub, Catalog::Publishing::Context.new(@pub.catalog_product, @pub))
      return render(json: { errors: [ "Há pendências na conferência." ], checks: checks.as_json }, status: :unprocessable_content) unless checks.ok?

      @pub.update!(status: "publicando", published_by: Current.user, ml_account_id: @pub.data["account_id"])
    end
    Catalog::PublishJob.perform_later(@pub.id)
    render json: payload(@pub.reload), status: :accepted
  end

  private

  # preenche a ficha do ML (ligação direta + IA). Sem force, não paga de novo para a mesma categoria. => erro ou nil
  def fill_specs(force:)
    cat = @pub.data.dig("category", "id")
    return nil if cat.blank? || (!force && @pub.data.dig("spec_fill", "category_id") == cat)

    result = Catalog::Publishing::SpecFill.call(@pub, user: Current.user)
    @pub.update!(data: @pub.data.merge("ml_attributes" => result.attributes, "ml_variation_attributes" => result.per_variation, "spec_fill" => result.summary))
    nil
  rescue Catalog::Publishing::SpecFill::Error => e
    @pub.update!(data: @pub.data.merge("spec_fill" => { "category_id" => cat, "error" => e.message, "at" => Time.current.iso8601 }))
    e.message
  end

  def new_draft(channel)
    ctx = Catalog::Publishing::Context.new(@product)
    data = Catalog::Publishing::Prefill.call(@product, ctx)
    @product.publications.create!(company: Current.company, channel: channel, data: data, ml_account_id: data["account_id"], created_by: Current.user)
  end

  def set_product
    @product = Current.company.catalog_products.find(params[:id])
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Produto não encontrado." ], status: :not_found)
  end

  def set_publication
    @pub = Current.company.catalog_publications.find(params[:id])
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Publicação não encontrada." ], status: :not_found)
  end

  def locked = render_errors([ "A publicação já foi enviada; não dá para mudar este rascunho." ], status: :unprocessable_content)
  def no_account = render_errors([ "Escolha uma conta do Mercado Livre conectada." ], status: :unprocessable_content)

  def payload(pub)
    ctx = Catalog::Publishing::Context.new(pub.catalog_product, pub)
    { publication: { id: pub.id, channel: pub.channel, status: pub.status, data: pub.data, results: pub.results.except(Catalog::Publishing::Publisher::PICTURES_KEY),
                     published_at: pub.published_at, updated_at: pub.updated_at,
                     checks: Catalog::Publishing::Checks.call(pub, ctx).as_json },
      context: context_json(ctx, pub),
      # contas desta publicação (14/12/2026): um rascunho por conta
      group: pub.group.map { |g| { id: g.id, account_id: g.ml_account_id || g.data["account_id"], nickname: g.ml_account&.nickname, status: g.status } } }
  end

  def context_json(ctx, pub)
    p = ctx.product
    { product: { id: p.id, name: p.name, kind: p.kind, sku: p.sku, source: p.source, erp_id: p.erp_id, brand: p.brand, model: p.model,
                 variation_axes: p.variation_axes, condition: p.condition, cost: ctx.cost_for(ctx.slots.first[:key]) },
      slots: ctx.slots.map do |s|
        pics = ctx.photos_for(s[:key])
        { key: s[:key], name: s[:name], sku: s[:sku], gtin: s[:gtin], stock: ctx.stock_for(s[:key]), stock_source: ctx.stock_source_for(s[:key]), cost: ctx.cost_for(s[:key]),
          photos: pics.size, cover_id: pics.first&.id }
      end,
      channels: ctx.channels, flex_available: pub ? flex_available(pub) : nil,
      listing_types: CatalogPublication::LISTING_TYPE_LABELS, max_listings: CatalogPublication::MAX_LISTINGS,
      # títulos sugeridos na criação ainda não publicados neste canal: o passo "Quantos anúncios?" preenche um por anúncio
      title_pool: p.unused_titles(pub&.channel || "mercado_livre", except: pub),
      photos: photos_json(ctx), photo_info: photo_info_json(ctx),
      # vazio na promoção = estas margens (Configurações › Promoções), como na seção Promoções
      company: margins_for(pub),
      max_pictures: ctx.max_pictures }
  end

  # margens da conta da publicação (Configurações por conta, 15/12/2026); sem conta, as da empresa
  def margins_for(pub)
    c = pub&.ml_account&.settings_company || Current.company
    { min_margin_pct: c.min_margin_pct&.to_f, max_margin_pct: c.max_margin_pct&.to_f }
  end

  # Fotos do produto por variação: as escolhidas (na ordem; a primeira é a capa) e as tiradas desta publicação
  # Fotos por variação (15/12/2026): os dados de cada foto vão uma vez só (photo_info); cada variação leva só os ids.
  # Antes iam repetidos em todas as variações — com 50 variações e ~500 fotos gerais a resposta passava de vários MB.
  def photos_json(ctx)
    ctx.slots.map do |s|
      kept = ctx.kept_for(s[:key])
      { key: s[:key], name: s[:name], kept_ids: kept.map(&:id), off_ids: (ctx.candidates_for(s[:key]) - kept).map(&:id) }
    end
  end

  def photo_info_json(ctx)
    ctx.photos.to_h do |a|
      [ a.id, { id: a.id, name: a.name, position: a.position, origin: a.origin, scene: a.scene, scene_label: a.scene && Catalog::Images::Gallery.label(a.scene),
                variation_key: a.variation_key, review_status: a.review_status, approved: ctx.approved?(a), clean: ctx.clean_cover?(a),
                url: AssetImagesController.path_for(a.id) } ]
    end
  end

  # Flex só aparece habilitado se a conta tem a assinatura ativa no ML (consulta guardada por 6 h; sem resposta: nil)
  def flex_available(pub)
    account = pub.ml_account || Current.company.ml_accounts.first
    return nil unless account&.status == "active"

    Rails.cache.fetch([ "ml-flex-available", account.id ], expires_in: 6.hours) do
      client = Catalog::Publishing::MlClientFor.call(pub)
      Array(client&.flex_subscriptions(account.seller_id)).any? { |s| s["mode"].to_s.upcase == "FLEX" && s["status"] == "in" }
    rescue Ml::Client::NotFound # conta sem assinatura do Flex: o ML responde 404 (antes a tela deixava marcar)
      false
    end
  rescue StandardError
    nil
  end
end
