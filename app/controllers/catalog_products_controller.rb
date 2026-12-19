# Produtos cadastrados no Lunna ("Criar Produto com IA", 26/11/2026). Escopo: Current.company. Escrita só admin.
#   GET    /api/catalog_products                 → lista (q, status)
#   GET    /api/catalog_products/:id             → um produto (com as imagens de referência, sem os bytes)
#   POST   /api/catalog_products                 → cria o rascunho (kind obrigatório)
#   PATCH  /api/catalog_products/:id             → salva os campos
#   DELETE /api/catalog_products/:id             → exclui o rascunho (só no Lunna)
#   POST   /api/catalog_products/:id/generate    → a IA preenche o rascunho (replace: true troca os textos da IA)
#   POST   /api/catalog_products/:id/assets      → anexa imagem de referência (data URL)
#   PATCH  /api/catalog_product_assets/:id       → muda a foto de referência de variação ("" = geral)
#   POST   /api/catalog_products/:id/references/swap → troca as fotos de duas variações entre si
#   GET    /api/catalog_product_assets/:id       → a imagem (bytes)
#   DELETE /api/catalog_product_assets/:id       → remove a imagem
#   GET    /api/catalog_products/sku_search      → busca SKUs para compor kits (produtos do ERP sincronizados no Lunna)
#   POST   /api/catalog_products/:id/reimport    → relê a ficha no ERP agora (admin; só leitura no ERP)
#   POST   /api/catalog_products/:id/erp_edit    → edita a ficha vinda do ERP (admin): mode lunna | erp; dry_run = prévia
#   POST   /api/catalog_products/:id/reset_override → volta um campo ajustado no Lunna ao valor do ERP (admin)
#   POST   /api/catalog_products/:id/photos      → adiciona uma foto (otimizada como as importadas; admin)
#   POST   /api/catalog_products/:id/images        → gera as fotos (recorte real + cenas pela IA) em segundo plano (admin)
#   POST   /api/catalog_products/:id/images/estimate → total de imagens e custo aproximado, antes de gerar (guarda o plano)
#   POST   /api/catalog_products/:id/images/notes    → a IA sugere a orientação de cada variação (até 10 por vez)
#   POST   /api/catalog_products/:id/images/order  → ordem das fotos (a primeira é a capa) (admin)
#   POST   /api/catalog_product_assets/:id/review  → aprova ou reprova uma foto gerada (admin)
#   POST   /api/catalog_product_assets/:id/art     → muda o texto de uma arte e redesenha (sem IA, sem custo) (admin)
#   POST   /api/catalog_product_assets/:id/regenerate → gera de novo uma foto (mesma cena e variação) (admin)
#   GET    /api/catalog_products/erp/:erp_id     → a ficha completa vinda do ERP de um produto (pelo id dele no ERP; a
#                                                   variação abre a ficha do pai), com estoque e custo PEPS da cópia
# A lista mostra os produtos criados no Lunna; ?source=erp lista os vindos do ERP (migração de 27/11/2026).
class CatalogProductsController < ApplicationController
  # Alterar: permissão "ver e alterar" de Produtos (SectionAuthorization, desde 08/12/2026). Gravar no ERP segue só de
  # administrador (regra de ouro 3).
  before_action :require_admin!, only: [ :stock_control, :create_stock_movement, :erp_edit, :erp_export_preview, :erp_export ]
  before_action :set_product, only: [ :stock_control, :stock_movements, :create_stock_movement, :show, :update, :destroy, :generate, :titles, :add_asset, :reimport, :erp_edit, :erp_export_preview, :erp_export, :reset_override, :add_photo,
                                      :generate_images, :order_images, :estimate_images, :image_notes, :swap_references ]

  EDITABLE = %i[
    name sku gtin unit price cost_price weight_net weight_gross package_width package_height package_length package_source
    stock_control initial_stock min_stock max_stock location preparation_days ncm cest icms_origin sped_item_type
    brand line model category condition sale_format description keywords seo_title seo_description video_url
    warranty supplier notes images_guidance reference_variations no_reference_skus use_component_references status
    kit_with_variations kit_simple_sku kit_simple_quantity kit_parent_sku kit_parent_quantity use_component_photos
  ].freeze
  JSON_FIELDS = %i[titles technical_sheet variation_axes variations kit_components common_components references regulatory].freeze

  def index
    scope = Current.company.catalog_products.order(updated_at: :desc)
    # "Criados no Lunna" (14/12/2026): continuam na lista depois de exportados/vinculados ao ERP (com o selo "No ERP")
    scope = params[:source] == "erp" ? scope.where(source: "erp") : scope.where("source = 'lunna' OR erp_exports <> '{}'::jsonb")
    scope = scope.where(status: params[:status]) if CatalogProduct::STATUSES.include?(params[:status])
    if params[:q].present?
      # mesma busca da seção Produtos: cada palavra em qualquer ordem, sem acento/maiúscula, parte do SKU
      fold = ->(col) { "translate(lower(coalesce(#{col}, '')), '#{OlistProduct::ACCENTS_FROM}', '#{OlistProduct::ACCENTS_TO}')" }
      I18n.transliterate(params[:q].to_s.downcase).split(/\s+/).compact_blank.first(8).each do |w|
        scope = scope.where("#{fold.('name')} LIKE :q OR #{fold.('sku')} LIKE :q OR #{fold.('gtin')} LIKE :q", q: "%#{CatalogProduct.sanitize_sql_like(w)}%")
      end
    end
    products = scope.limit(200).to_a
    # só os ids das capas: carregar as fotos inteiras pesaria na memória (até 80 por produto, 18/12/2026)
    covers = CatalogProductAsset.where(catalog_product_id: products.map(&:id), kind: %w[foto referencia]).order(:kind, :position, :id)
                                .pluck(:catalog_product_id, :id).each_with_object({}) { |(pid, id), h| h[pid] ||= id }
    render json: { products: products.map { |p| summary(p, covers[p.id]) }, total: scope.count }
  end

  def show
    render json: detail(@product)
  end

  def reimport
    return render_errors([ "Só fichas vindas do ERP podem ser reimportadas." ], status: :unprocessable_content) unless @product.from_erp?

    result = Erp::CatalogImport.call(Current.company, erp_ids: [ @product.erp_id ])
    if result.errors.any? || result.skipped.any?
      msg = result.errors.first&.dig(:error) || "não importado: #{result.skipped.first[:reason]}"
      return render_errors([ "Não foi possível reimportar: #{msg}" ], status: :unprocessable_content)
    end
    render json: detail(@product.reload)
  end

  def erp_edit
    mode = params[:mode] == "erp" ? "erp" : "lunna"
    raw = params.to_unsafe_h.slice("fields", "variations", "kit_components", "variation_components", "photos")
    result = Erp::CatalogEdit.new(Current.company, user: Current.user).call(@product, raw, mode: mode, dry_run: ActiveModel::Type::Boolean.new.cast(params[:dry_run]) == true)
    render json: { product: detail(result.product), changes: result.changes, erp: result.erp }
  rescue Erp::CatalogEdit::Invalid => e
    render_errors([ e.message ], status: :unprocessable_content)
  rescue ActiveRecord::RecordInvalid => e
    render_errors(e.record.errors.full_messages, status: :unprocessable_content)
  end

  # Exportar para o ERP (11/12/2026): prévia (o que vai, o que fica de fora, SKU já existente) e a criação/vínculo.
  def erp_export_preview
    r = Erp::OlistProductExport.new(Current.company, user: Current.user).preview(@product)
    render json: { status: r.status, existing: r.existing, preview: r.preview }
  rescue Erp::OlistProductExport::Invalid, Olist::Client::Error => e
    render_errors([ e.message ], status: :unprocessable_content)
  end

  def erp_export
    link = ActiveModel::Type::Boolean.new.cast(params[:link]) == true
    r = Erp::OlistProductExport.new(Current.company, user: Current.user).call(@product, link: link)
    return render(json: { status: r.status, existing: r.existing }, status: :conflict) if r.status == "exists"

    render json: { status: r.status, olist_id: r.olist_id, warnings: r.warnings, product: detail(r.product.reload) }
  rescue Erp::OlistProductExport::Invalid => e
    render_errors([ e.message ], status: :unprocessable_content)
  rescue StandardError => e
    Rails.logger.error("erp_export #{@product.id}: #{e.class}: #{e.message}")
    render_errors([ "Erro inesperado ao exportar (#{e.class.name.demodulize}). Confira no ERP se o produto foi criado antes de tentar de novo." ], status: :unprocessable_content)
  end

  # Lançar estoque no Lunna (14/12/2026; empresa com custo e estoque no Lunna). GET: histórico e saldo/custo PEPS por
  # variação; POST {kind: E|S|B, quantity, unit_cost, moved_on, deposit, note, variation_key}: grava e devolve o mesmo.
  def stock_movements
    render json: stock_movements_json(@product)
  end

  def create_stock_movement
    return render_errors([ "Produto do ERP: o estoque dele vem do ERP." ], status: :unprocessable_content) if @product.from_erp?

    Stock::Record.call(@product, params.permit(:kind, :quantity, :unit_cost, :moved_on, :deposit, :note, :variation_key, :ml_account_id).to_h.symbolize_keys, user: Current.user)
    render json: stock_movements_json(@product.reload), status: :created
  rescue Stock::Record::Invalid => e
    render_errors([ e.message ], status: :unprocessable_content)
  end

  # "Controle de estoque único" do produto (14/12/2026): PATCH {stock_unified, stock_unified_source: erp|lunna}
  def stock_control
    unified = ActiveModel::Type::Boolean.new.cast(params[:stock_unified]) == true
    source = params[:stock_unified_source].to_s
    return render_errors([ "Escolha a origem do controle único: ERP ou Lunna." ], status: :unprocessable_content) if unified && !%w[erp lunna].include?(source)

    @product.update!(stock_unified: unified, stock_unified_source: unified ? source : nil)
    render json: stock_movements_json(@product)
  end

  def reset_override
    Erp::CatalogEdit.new(Current.company, user: Current.user).reset!(@product, params[:field].to_s)
    # fotos: relê já no ERP (só leitura) para voltar às dele; se o ERP não responder, a atualização automática faz depois
    reread_from_erp(@product) if params[:field].to_s == "images"
    render json: detail(@product.reload)
  rescue Erp::CatalogEdit::Invalid => e
    render_errors([ e.message ], status: :unprocessable_content)
  end

  def add_photo
    m = params[:data].to_s.match(%r{\Adata:(image/(?:png|jpeg|webp));base64,(.+)\z}m)
    return render_errors([ "Envie uma imagem PNG, JPG ou WEBP." ], status: :unprocessable_content) unless m

    bytes, mime = Erp::ImageOptimizer.call(Base64.decode64(m[2]), m[1])
    return render_errors([ "Imagem maior que 8 MB." ], status: :unprocessable_content) if bytes.bytesize > CatalogProductAsset::MAX_BYTES

    # foto enviada pelo usuário (inclusive "Trocar" das fotos com IA): já é aprovada
    asset = @product.assets.create!(kind: "foto", mime: mime, data: bytes, name: params[:name].to_s.first(120), origin: "real", review_status: "aprovada",
                                    variation_key: params[:variation_key].presence, position: @product.assets.where(kind: "foto").maximum(:position).to_i + 1)
    render json: asset_json(asset), status: :created
  end

  def by_erp
    erp_id = params[:erp_id].to_i
    parent = Current.company.olist_products.find_by(olist_id: erp_id)&.parent_olist_id
    product = Current.company.catalog_products.find_by(source: "erp", erp_id: [ erp_id, parent ].compact) ||
              Current.company.catalog_products.where(source: "erp").find_by("variations @> ?", [ { erp_id: erp_id } ].to_json)
    return render_errors([ "Este produto ainda não foi importado do ERP." ], status: :not_found) unless product

    render json: detail(product)
  end

  def create
    product = Current.company.catalog_products.new(product_params.merge(created_by: Current.user))
    product.kind = params[:kind].to_s
    product.sale_format = "kit" if product.kind == "kit" && !params.key?(:sale_format)
    product.save!
    render json: detail(product), status: :created
  rescue ActiveRecord::RecordInvalid => e
    render_errors(e.record.errors.full_messages, status: :unprocessable_content)
  end

  def update
    attrs = product_params
    # medidas digitadas na tela passam a ser do usuário (a IA não troca mais)
    if (%w[package_width package_height package_length weight_gross] & attrs.keys.map(&:to_s)).any? && !attrs.key?(:package_source)
      attrs[:package_source] = "usuario"
    end
    @product.assign_attributes(attrs)
    missing = @product.missing_photos_message if attrs[:status] == "pronto"
    return render_errors([ missing ], status: :unprocessable_content) if missing

    @product.save!
    render json: detail(@product)
  rescue ActiveRecord::RecordInvalid => e
    render_errors(e.record.errors.full_messages, status: :unprocessable_content)
  end

  def destroy
    # 14/12/2026: excluir só o que é só do Lunna; produto no ERP ou com anúncio publicado fica (os anúncios dependem dele)
    return render_errors([ "Este produto está no ERP: exclua por lá ou na lista do ERP." ], status: :unprocessable_content) if @product.from_erp?
    if @product.publications.where(status: %w[publicado parcial]).exists?
      return render_errors([ "Este produto tem anúncio publicado no Mercado Livre e não pode ser excluído." ], status: :unprocessable_content)
    end

    @product.destroy!
    head :no_content
  end

  def generate
    missing = @product.missing_photos_message
    return render_errors([ missing ], status: :unprocessable_content) if missing

    Catalog::AiDraft.call(@product, replace: ActiveModel::Type::Boolean.new.cast(params[:replace]) == true)
    @product.save!
    render json: detail(@product)
  rescue Catalog::AiDraft::Error => e
    @product.update_columns(ai_error: e.message.truncate(250), updated_at: Time.current)
    render_errors([ e.message ], status: :unprocessable_content)
  rescue ActiveRecord::RecordInvalid => e
    render_errors(e.record.errors.full_messages, status: :unprocessable_content)
  end

  # "Refazer títulos e palavras-chave" (18/12/2026): só esses dois campos, a partir das buscas reais; o resto não muda.
  def titles
    return render_errors([ "Informe o nome do produto antes." ], status: :unprocessable_content) if @product.name.blank?

    result = Catalog::TitleWriter.call(@product, ml_client: Catalog::SearchClient.for(Current.company))
    if result[:titles].empty?
      return render_errors([ "A IA não devolveu títulos de #{CatalogProduct::TITLE_MIN} a #{CatalogProduct::TITLE_MAX} caracteres. Tente de novo." ], status: :unprocessable_content)
    end

    @product.update!({ titles: result[:titles], keyword_research: result[:research], keywords: result[:keywords] }.compact)
    render json: detail(@product).merge("title_warnings" => result[:warnings])
  rescue Ai::JsonChat::Error => e
    render_errors([ e.message ], status: :unprocessable_content)
  end

  def add_asset
    vkey = params[:variation_key].presence
    if vkey && (vkey = @product.reference_key(vkey)).nil?
      return render_errors([ "Esta variação não existe neste produto." ], status: :unprocessable_content)
    end
    problem = reference_limit_problem(@product, vkey, total: true)
    return render_errors([ problem ], status: :unprocessable_content) if problem

    m = params[:data].to_s.match(%r{\Adata:(image/(?:png|jpeg|webp));base64,(.+)\z}m)
    return render_errors([ "Envie uma imagem PNG, JPG ou WEBP." ], status: :unprocessable_content) unless m

    bytes = Base64.decode64(m[2])
    return render_errors([ "Imagem maior que 8 MB." ], status: :unprocessable_content) if bytes.bytesize > CatalogProductAsset::MAX_BYTES

    # variation_key: foto real de uma variação (fotos com IA de cada cor/tom, 29/11/2026)
    asset = @product.assets.create!(kind: "referencia", mime: m[1], data: bytes, name: params[:name].to_s.first(120), origin: "real",
                                    variation_key: vkey, position: @product.assets.maximum(:position).to_i + 1)
    render json: asset_json(asset), status: :created
  end

  # foto de referência que estava na variação errada (ou nas gerais)
  def move_reference
    a = asset_scope.where(kind: "referencia").find(params[:id])
    product = a.catalog_product
    vkey = params[:variation_key].presence
    if vkey && (vkey = product.reference_key(vkey)).nil?
      return render_errors([ "Esta variação não existe neste produto." ], status: :unprocessable_content)
    end
    problem = reference_limit_problem(product, vkey) if vkey != a.variation_key
    return render_errors([ problem ], status: :unprocessable_content) if problem

    a.update!(variation_key: vkey)
    render json: detail(product)
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Imagem não encontrada." ], status: :not_found)
  end

  def swap_references
    from, to = [ params[:from], params[:to] ].map { |k| @product.reference_key(k.to_s) }
    return render_errors([ "Esta variação não existe neste produto." ], status: :unprocessable_content) unless from && to

    refs = @product.assets.where(kind: "referencia").reorder(nil)
    a, b = [ from, to ].map { |k| refs.where(variation_key: k).pluck(:id) }
    CatalogProductAsset.transaction do
      refs.where(id: a).update_all(variation_key: to)
      refs.where(id: b).update_all(variation_key: from)
    end
    render json: detail(@product)
  end

  def asset
    a = asset_scope.find(params[:id])
    send_data a.data, type: a.mime, disposition: "inline"
  rescue ActiveRecord::RecordNotFound
    head :not_found
  end

  # Fotos com IA (29/11/2026): recorte da foto real (capa, fundo branco) e cenas geradas a partir dela, com conferência.
  def generate_images
    return render_errors([ "Já há uma geração de fotos em andamento." ], status: :unprocessable_content) if images_running?(@product)
    kit = @product.kind == "kit" && !@product.no_reference_skus && @product.component_skus.any? # kit: fotos dos componentes
    return generate_images_plan if params.key?(:plan)

    if @product.assets.where(kind: "referencia").none? && !kit
      return render_errors([ "Anexe ao menos uma foto real do produto em Referências." ], status: :unprocessable_content)
    end

    opts = params.permit(:white, :cenario, :pessoas, :single, scenes: [], arts: [], variation_keys: []).to_h
    # Orientações para as imagens (18/12/2026): guardadas no produto, valem para esta e as próximas gerações
    @product.update!(images_guidance: params[:images_guidance].to_s.strip.first(1000).presence) if params.key?(:images_guidance)
    # "" = o produto (o Rails troca [null] por [] no JSON); lista vazia = produto e todas as variações com foto real
    opts["variation_keys"].present? ? opts["variation_keys"] = opts["variation_keys"].map(&:presence) : opts.delete("variation_keys")
    start_images_job(@product, opts)
    render json: detail(@product.reload), status: :accepted
  end

  # Antes de gerar (18/12/2026): quantas imagens e o custo aproximado. Com "plan" (imagens próprias por variação) guarda o
  # plano; sem ele, estima a geração comum (images/arts calculados na tela a partir das opções marcadas).
  def estimate_images
    estimate = Catalog::Images::Estimate.new(Catalog::Images::Config.new(Current.company))
    return render json: { estimate: estimate.call(params[:images].to_i.clamp(0, 2000), arts: params[:arts].to_i) } unless params.key?(:plan)

    save_images_plan
    render json: plan_json(estimate)
  end

  def image_notes
    keys = Array(params[:keys]).map(&:to_s).first(Catalog::Images::VariationNotes::BATCH)
    render json: { notes: Catalog::Images::VariationNotes.new(@product, user: Current.user).call(keys) }
  rescue Catalog::Images::Config::Error, Catalog::Images::OpenRouter::Error, Catalog::Images::Tools::Error => e
    render_errors([ "Não foi possível sugerir as orientações: #{e.message}" ], status: :unprocessable_content)
  end

  def order_images
    ids = Array(params[:ids]).map(&:to_i)
    fotos = @product.assets.where(kind: "foto", id: ids)
    ids.each_with_index { |id, i| fotos.where(id: id).update_all(position: i + 1) }
    render json: detail(@product.reload)
  end

  def review_image
    a = asset_scope.where(kind: "foto").find(params[:id])
    status = params[:status].to_s
    return render_errors([ "Situação inválida." ], status: :unprocessable_content) unless %w[aprovada reprovada pendente].include?(status)

    a.update!(review_status: status)
    CatalogImageGeneration.where(asset_id: a.id, purpose: "cena").update_all(status: { "aprovada" => "aprovada", "reprovada" => "descartada" }.fetch(status, "gerada"), updated_at: Time.current)
    render json: detail(a.catalog_product)
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Imagem não encontrada." ], status: :not_found)
  end

  # texto da arte editado pelo usuário: redesenha a partir do recorte real (sem IA) e volta a aguardar aprovação
  def edit_art
    a = asset_scope.where(kind: "foto", origin: "arte").find(params[:id])
    title = params[:title].to_s.strip.first(Catalog::Images::ArtText::TITLE_MAX + 6)
    items = Array(params[:items]).first(Catalog::Images::ArtText::MAX_ITEMS).map do |it|
      it = it.respond_to?(:permit) ? it.permit(:text, :detail).to_h : it.to_h
      { text: it["text"].to_s.strip.first(60), detail: it["detail"].to_s.strip.first(60) }
    end
    return render_errors([ "Escreva o título e ao menos um item." ], status: :unprocessable_content) if title.blank? || items.none? { |i| i[:text].present? }

    Catalog::Images::ArtRender.edit!(a, title: title, support: params[:support].to_s.strip.first(90), items: items)
    render json: detail(a.catalog_product)
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Arte não encontrada." ], status: :not_found)
  rescue Catalog::Images::Tools::Error => e
    render_errors([ e.message ], status: :unprocessable_content)
  end

  def regenerate_image
    a = asset_scope.where(kind: "foto").find(params[:id])
    return render_errors([ "Só fotos geradas podem ser geradas de novo." ], status: :unprocessable_content) if a.scene.blank?
    return render_errors([ "Já há uma geração de fotos em andamento." ], status: :unprocessable_content) if images_running?(a.catalog_product)

    # "Reprovar e gerar nova" (14/12/2026): reprova esta e gera outra que fuja da proposta dela
    avoid = ActiveModel::Type::Boolean.new.cast(params[:avoid]) == true
    a.update!(review_status: "reprovada") if avoid
    # orientação do usuário para a nova (o que ficou ruim, o que quer) — vai junto com o "evitar"
    start_images_job(a.catalog_product, { "asset_id" => a.id, "avoid" => avoid, "note" => params[:note].to_s.squish.first(500).presence })
    render json: detail(a.catalog_product.reload), status: :accepted
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Imagem não encontrada." ], status: :not_found)
  end

  def remove_asset
    asset_scope.find(params[:id]).destroy!
    head :no_content
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Imagem não encontrada." ], status: :not_found)
  end

  # Kit = 1 produto com variações + 1 produto simples: confere os dois SKUs, lista as variações do pai e sugere os SKUs.
  #   GET /api/catalog_products/kit_parts?simple=LS-DIF&parent=LS-SCN01
  def kit_parts
    render json: Catalog::KitParts.call(Current.company, simple: params[:simple], parent: params[:parent])
  end

  # Produtos do ERP (sincronizados no Lunna) para compor kits: SKU, nome, EAN, preço, custo. Variação-pai fica de fora
  # (não é vendável); kits entram (um kit pode ter outro kit). Neutro de ERP: hoje a fonte é o Olist.
  def sku_search
    q = params[:q].to_s.strip
    return render json: { items: [] } if q.size < 2

    like = "%#{OlistProduct.sanitize_sql_like(q)}%"
    rows = Current.company.olist_products.where(hidden_at: nil).where.not(status: "E").where.not(variation_kind: "P")
                  .where.not(sku: [ nil, "" ]).where("sku ILIKE :q OR description ILIKE :q OR gtin ILIKE :q", q: like)
                  .order(Arel.sql("CASE WHEN sku ILIKE #{OlistProduct.connection.quote("#{q}%")} THEN 0 ELSE 1 END"), :description).limit(15)
    items = rows.map { |p| { sku: p.sku, name: p.description, gtin: p.gtin, unit: p.unit, price: p.price&.to_f,
                             cost: (p.fifo_unit_cost || p.cost_price)&.to_f, kit: p.kind == "K", source: "erp" } }
    # 13/12/2026: também os produtos criados no Lunna, mesmo antes de irem ao ERP (o SKU do ERP vale se existir nos dois)
    lunna = Current.company.catalog_products.where(source: "lunna").where.not(sku: [ nil, "" ]).where.not(id: params[:exclude].presence)
                   .where("sku ILIKE :q OR name ILIKE :q OR gtin ILIKE :q", q: like).order(:name).limit(15)
    seen = items.map { |i| i[:sku].to_s.downcase }.to_set
    lunna.each do |p|
      next if seen.include?(p.sku.downcase)

      items << { sku: p.sku, name: p.name, gtin: p.gtin, unit: p.unit, price: p.price&.to_f, cost: p.cost_price&.to_f, kit: p.kind == "kit", source: "lunna" }
    end
    render json: { items: items.first(20) }
  end

  private

  # Geração de fotos sem sinal de vida há IMAGES_STALE (o serviço de tarefas caiu, ex.: falta de memória em 11/12/2026):
  # a tela mostra "parou; tente de novo" e uma nova geração pode começar.
  IMAGES_STALE = 12.minutes
  IMAGES_STALE_MESSAGE = "A geração das fotos parou; tente de novo.".freeze

  def self.images_job_view(job, now: Time.current)
    job = (job || {}).dup
    return job unless %w[queued running].include?(job["state"])

    last = [ job["beat_at"], job["started_at"] ].compact.filter_map { |t| Time.zone.parse(t.to_s) rescue nil }.max
    return job if last.nil? || last > now - IMAGES_STALE

    job.merge("state" => "failed", "message" => IMAGES_STALE_MESSAGE, "stale" => true)
  end

  def reference_limit_problem(product, vkey, total: false)
    refs = product.assets.where(kind: "referencia").reorder(nil)
    per = CatalogProduct::REFERENCES_PER_VARIATION
    return "No máximo #{per} fotos por variação." if vkey && refs.where(variation_key: vkey).count >= per

    "No máximo #{product.reference_limit} fotos de referência." if total && refs.count >= product.reference_limit
  end

  def save_images_plan
    raw = params[:plan].respond_to?(:to_unsafe_h) ? params[:plan].to_unsafe_h : {}
    @product.update!(images_plan: Catalog::Images::VariationPlan.normalize(raw, @product))
  end

  def plan_json(estimate)
    plan = Catalog::Images::VariationPlan.new(@product)
    sample = params[:sample_key].presence
    count = plan.pending_count(sample: sample)
    { plan: @product.images_plan, own: plan.own.size, common: plan.common.size, variations: plan.ready.size, total: plan.total,
      done: plan.total - plan.pending_count, without_photo: plan.without_photo.map { |k| plan.label(k) },
      estimate: estimate.call(count, arts: sample ? 0 : plan.arts_pending) }
  end

  # Só gera o número de imagens que o usuário confirmou: se algo mudou desde a confirmação, pede para conferir de novo.
  def generate_images_plan
    save_images_plan
    @product.update!(images_guidance: params[:images_guidance].to_s.strip.first(1000).presence) if params.key?(:images_guidance)
    missing = @product.missing_photos_message
    return render_errors([ missing ], status: :unprocessable_content) if missing

    plan = Catalog::Images::VariationPlan.new(@product)
    sample = params[:sample_key].presence
    count = plan.pending_count(sample: sample)
    return render_errors([ "Nenhuma variação escolhida tem foto real. Anexe a foto de cada uma." ], status: :unprocessable_content) if plan.ready.empty?
    return render_errors([ "Não falta nenhuma imagem desta galeria." ], status: :unprocessable_content) if count.zero?
    if params[:confirmed_images].to_i != count
      return render_errors([ "O total mudou para #{count} imagens. Confira o resumo e confirme de novo." ], status: :unprocessable_content)
    end

    start_images_job(@product, { "plan" => true, "sample_key" => sample }.compact)
    render json: detail(@product.reload), status: :accepted
  end

  def images_running?(product)
    %w[queued running].include?(self.class.images_job_view(product.images_job)["state"])
  end

  def start_images_job(product, opts)
    product.update_columns(images_job: { "state" => "queued", "started_at" => Time.current.iso8601 })
    Catalog::GenerateImagesJob.perform_later(product.id, Current.user.id, opts)
  end

  def reread_from_erp(product)
    Erp::CatalogImport.call(Current.company, erp_ids: [ product.erp_id ])
  rescue StandardError => e
    Rails.logger.warn("[catalog] releitura do ERP falhou: #{e.class}: #{e.message}")
  end

  def set_product
    @product = Current.company.catalog_products.find(params[:id])
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Produto não encontrado." ], status: :not_found)
  end

  def asset_scope = CatalogProductAsset.joins(:catalog_product).where(catalog_products: { company_id: Current.company.id })

  def product_params
    attrs = params.permit(*EDITABLE).to_h.symbolize_keys
    JSON_FIELDS.each do |field|
      next unless params.key?(field)

      raw = params[field]
      attrs[field] = raw.respond_to?(:to_unsafe_h) ? raw.to_unsafe_h : (raw.is_a?(Array) ? raw.map { |x| x.respond_to?(:to_unsafe_h) ? x.to_unsafe_h : x } : raw)
    end
    attrs
  end

  def erp_numbers(p)
    return {} unless p.from_erp? && p.erp_id

    o = Current.company.olist_products.find_by(olist_id: p.erp_id)
    return {} unless o

    { cost: Olist::UnitCost.cost_of(o)&.value&.to_f, stock: o.stock_available&.to_f, erp_id: p.erp_id }
  end

  def summary(p, cover_id)
    { id: p.id, kind: p.kind, status: p.status, name: p.name, sku: p.sku, price: p.price&.to_f,
      variations_count: p.variations.size, components_count: p.kit_components.size, updated_at: p.updated_at,
      ai_generated_at: p.ai_generated_at, review_count: p.ai_review.size, exported: p.erp_exports.present?,
      # mesmas colunas da lista de produtos do ERP (11/12/2026): custo e estoque cadastrados no Lunna, e a capa
      cost: p.cost_price&.to_f, stock: p.variations.any? ? p.variations.sum { |v| v["stock"].to_f } : p.initial_stock&.to_f,
      # já no ERP (exportado/vinculado): custo e estoque da cópia sincronizada do ERP
      **erp_numbers(p),
      cover_asset_id: cover_id }
  end

  def detail(p)
    p.as_json(except: %w[company_id]).merge(
      "assets" => p.assets.reset.select(*(CatalogProductAsset.column_names - %w[data])).map { |a| asset_json(a) }, # sem os bytes
      "reference_limit" => p.reference_limit,
      "ai_brands" => { draft: Ai::Platform.brands(Ai::Platform.text_model, Ai::Platform.vision_model),
                       photos: Ai::Platform.brands(Ai::Platform.vision_model, Ai::Platform.image_model) },
      "components_info" => components_info(p),
      # produto criado no Lunna: o mesmo formato, com o estoque e o custo cadastrados no Lunna (11/12/2026)
      "erp_stock" => p.from_erp? ? Erp::CatalogStock.call(Current.company, p) : lunna_stock(p),
      "stock_source" => p.from_erp? ? "erp" : "lunna",
      # anúncios vinculados ao produto, por canal de venda (28/11/2026)
      "channels" => Catalog::ChannelListings.call(Current.company, p), # também os produtos do Lunna (Anunciar, 30/11/2026)
      "erp_name" => p.from_erp? ? (p.erp_key == "olist" ? "Olist" : p.erp_key) : nil,
      "images_info" => p.from_erp? ? nil : images_info(p)
    )
  end

  def lunna_stock(p)
    vars = Array(p.variations).to_h { |v| [ v["key"], { stock: v["stock"]&.to_f, cost: p.cost_price&.to_f } ] }
    { stock: p.initial_stock&.to_f, total_stock: vars.any? ? vars.values.sum { |v| v[:stock].to_f } : p.initial_stock&.to_f,
      cost: p.cost_price&.to_f, variations: vars, parts: [] }
  end

  # fotos com IA: andamento, cenas da galeria e quanto ainda dá para gerar hoje (limite da conta)
  def images_info(p)
    cfg = Catalog::Images::Config.new(Current.company)
    { job: self.class.images_job_view(p.images_job), max_gallery: Catalog::Images::Gallery::MAX_GALLERY, daily_limit: cfg.daily_limit, remaining_today: cfg.remaining_today, color_product: Catalog::Images::Gallery.color_product?(p),
      arts: Catalog::Images::ArtText::ARTS.map { |k, v| { key: k, label: v[:label] } },
      kit: p.kind == "kit" && p.component_skus.any? && !p.no_reference_skus,
      scenes: Catalog::Images::Gallery::SCENES.map { |k, v| { key: k, label: v[:label], default: Catalog::Images::Gallery::DEFAULT_SCENES.include?(k), variation: v[:variation] == true } },
      plan: p.images_plan }
  end

  def asset_json(a) = { id: a.id, kind: a.kind, name: a.name, mime: a.mime, variation_key: a.variation_key, position: a.position, from_erp: a.source_url.present?,
                         origin: a.origin, review_status: a.review_status, scene: a.scene, scene_label: a.scene && Catalog::Images::Gallery.label(a.scene),
                         check: a.check, source_asset_id: a.source_asset_id }

  # nome e custo dos SKUs usados como componentes (para a tela mostrar e somar o custo do kit)
  # Razões do produto (14/12/2026): um por conta no modo Lunna, ou o único (controle único pelo Lunna); cada um com as
  # variações (saldo, custo PEPS, histórico).
  def stock_movements_json(p)
    slots = p.variations.any? ? p.variations.map { |v| [ v["key"], v["attrs"].to_h.values.join(" / ").presence || v["sku"] ] } : [ [ nil, nil ] ]
    accounts = Current.company.ml_accounts.index_by(&:id)
    { lunna_stock: Current.company.lunna_stock?, kinds: StockMovement::KINDS,
      stock_unified: p.stock_unified, stock_unified_source: p.stock_unified_source,
      accounts: Current.company.ml_accounts.order(:nickname).map { |a| { id: a.id, nickname: a.nickname, cost_source: a.cost_source } },
      ledgers: Stock::Ledger.ledgers(p).map do |ledger|
        { ml_account_id: ledger, label: ledger ? accounts[ledger]&.nickname : "Controle único (todas as contas)",
          slots: slots.map { |key, name| ledger_slot_json(p, key, name, ledger) } }
      end }
  end

  def ledger_slot_json(p, key, name, ledger)
    list = Stock::Ledger.movements(p, key, ledger).chronological.to_a
    fifo = Stock::Fifo.call(list)
    { variation_key: key, name: name, balance: fifo.balance, unit_cost: fifo.unit_cost&.to_f, stock_value: fifo.stock_value,
      shortfall: fifo.shortfall, layers: fifo.layers,
      movements: list.reverse.map { |m| { id: m.id, kind: m.kind, quantity: m.quantity.to_f, unit_cost: m.unit_cost&.to_f, moved_on: m.moved_on,
                                           deposit: m.deposit, note: m.note, balance_after: m.balance_after&.to_f, origin: m.origin,
                                           user: m.user&.name, created_at: m.created_at } } }
  end

  def components_info(p)
    skus = (p.kit_components + p.common_components + p.variations.flat_map { |v| Array(v["components"]) }).map { |c| c["sku"] }.uniq
    return {} if skus.empty?

    info = Current.company.catalog_products.where(source: "lunna", sku: skus).each_with_object({}) do |c, h|
      h[c.sku] = { name: c.name, cost: c.cost_price&.to_f, price: c.price&.to_f, gtin: c.gtin, source: "lunna" }
    end
    Current.company.olist_products.where(sku: skus).where.not(status: "E").order(:updated_at).each_with_object(info) do |o, h|
      h[o.sku] = { name: o.description, cost: (o.fifo_unit_cost || o.cost_price)&.to_f, price: o.price&.to_f, gtin: o.gtin }
    end
  end
end
