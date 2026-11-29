# Gera as fotos de um produto do "Criar Produto com IA" (29/11/2026) — roda em Catalog::GenerateImagesJob.
#
# Para o produto e para cada variação (ou kit da variação) que tem foto real:
#   - capa e outros ângulos em fundo branco: recorte da foto real (Tools), sem IA no produto e sem custo;
#   - kit: a capa é a montagem dos recortes reais dos componentes (tamanhos relativos pela embalagem, quantidades);
#   - artes com texto (ArtText + bin/catalog_art.py): o recorte real com textos escritos pelo código, só com dados da
#     ficha; arte sem dados suficientes é pulada com aviso; o usuário pode editar o texto antes de aprovar;
#   - cenas (Gallery::SCENES): a IA recebe as fotos reais e monta a cena; cada foto passa pela conferência (Checker).
#     Reprovada na conferência: é refeita UMA vez; se reprovar de novo, fica com o aviso para o usuário decidir.
# Tudo entra como foto "pendente": só vai para a galeria do produto quando o usuário aprova (foto a foto).
# Cada chamada paga fica em CatalogImageGeneration (custo real). Para no limite diário de cenas da conta.
# Nada vai ao marketplace nem ao ERP.
module Catalog
  module Images
    class Generator
      MAX_REFS = 3

      # foto usada como referência (anexada, da ficha do componente ou a montagem do kit)
      RefImage = Struct.new(:id, :data, :mime) do
        def data_url = "data:#{mime};base64,#{Base64.strict_encode64(data)}"
      end
      Source = Struct.new(:key, :refs, :kit, :missing, keyword_init: true)

      def initialize(product, user:, config: nil, router: nil, tools: Tools, kit_source: nil)
        @product = product
        @user = user
        @config = config || Config.new(product.company)
        @router = router
        @tools = tools
        @kit_source = kit_source
        @cutouts = {}
      end

      # options: "white" (bool), "arts" ([chaves]), "scenes" ([chaves]), "variation_keys" ([nil = produto, chaves]),
      #          "asset_id" (gerar de novo uma foto: mesma cena e variação)
      def call(options)
        opts = options.to_h.stringify_keys
        progress(state: "running", total: 0, done: 0, message: nil, warnings: [], started_at: Time.current.iso8601, cost_usd: 0)
        tasks = opts["asset_id"] ? regenerate_tasks(opts["asset_id"]) : tasks_for(opts)
        raise Config::Error, "Nada para gerar: anexe a foto real do produto (ou da variação) e escolha capa, artes ou cenas." if tasks.empty?

        progress(total: tasks.size)
        tasks.each_with_index do |t, i|
          if t[:kind] == :scene && @config.remaining_today <= 0
            warn!("Limite diário de cenas desta conta atingido; continue amanhã.")
            break
          end

          send(t[:kind], t)
          progress(done: i + 1)
        end
        progress(state: "done", finished_at: Time.current.iso8601)
      rescue Config::Error, Tools::Error, OpenRouter::Error => e
        progress(state: "failed", message: e.message, finished_at: Time.current.iso8601)
      end

      private

      def tasks_for(opts)
        keys = opts.key?("variation_keys") ? Array(opts["variation_keys"]) : [ nil ] + @product.variations.map { |v| v["key"] }
        scenes = Array(opts["scenes"] || Gallery::DEFAULT_SCENES) & Gallery::SCENES.keys
        art_keys = Array(opts["arts"]) & ArtText::ARTS.keys
        texts = art_keys.any? ? art_texts(art_keys) : {}
        keys.flat_map do |key|
          src = source_for(key)
          next [] unless src

          list = []
          if opts.fetch("white", true)
            list << { kind: :white, key: key, scene: "capa", src: src }
            src.refs[1..Gallery::MAX_WHITE_EXTRA].to_a.each { |r| list << { kind: :white_extra, key: key, scene: "branco", src: src, ref: r } } unless src.kit
          end
          texts.each { |k, art| list << { kind: :art, key: key, scene: "arte_#{k}", src: src, art: art, art_key: k } }
          list + scenes.map { |s| { kind: :scene, key: key, scene: s, src: src } }
        end
      end

      def regenerate_tasks(asset_id)
        a = @product.assets.find(asset_id)
        src = source_for(a.variation_key) or raise Config::Error, "Sem foto real para gerar de novo."

        case a.scene
        when "capa" then [ { kind: :white, key: a.variation_key, scene: "capa", src: src, replace: a } ]
        when "branco" then [ { kind: :white_extra, key: a.variation_key, scene: "branco", src: src, replace: a,
                               ref: src.refs.find { |r| r.id == a.source_asset_id } || src.refs.first } ]
        when /\Aarte_/ then [ { kind: :art, key: a.variation_key, scene: a.scene, src: src, art: a.check["arte"], art_key: a.scene.delete_prefix("arte_"), replace: a } ]
        else [ { kind: :scene, key: a.variation_key, scene: a.scene, src: src, replace: a } ]
        end
      end

      # De onde vêm as fotos reais de cada alvo: as anexadas no produto/variação; no kit (com "usar as fotos dos produtos
      # do kit" ou sem foto própria), as fotos reais dos componentes, montadas numa só.
      def source_for(key)
        own = @product.assets.where(kind: "referencia", variation_key: key).order(:position, :id).map { |a| RefImage.new(a.id, a.data, a.mime) }
        comps = kit_components(key)
        if comps.any? && (own.empty? || (@product.use_component_photos && !@product.no_reference_skus))
          parts = kit_source.parts(comps)
          kit_source.missing.each { |sku| warn!("Componente #{sku} sem foto real (nem na ficha do ERP nem no anúncio): ficou fora da montagem do kit.") }
          return nil if parts.empty?

          png = @tools.compose(parts.map { |p| { png: @tools.cutout(p.photo), qty: p.qty, scale: p.scale } })
          @cutouts[key] = png
          montage = RefImage.new(nil, @tools.white(png), "image/jpeg")
          return Source.new(key: key, kit: true, refs: [ montage ] + parts.map { |p| RefImage.new(nil, p.photo, p.mime) })
        end
        own.any? ? Source.new(key: key, kit: false, refs: own) : nil
      end

      def kit_components(key)
        return [] unless @product.kind == "kit" && !@product.no_reference_skus

        if @product.kit_with_variations
          v = key && @product.variations.find { |x| x["key"] == key }
          v ? @product.components_for(v.merge("kit" => true)) : []
        else
          key.nil? ? Array(@product.kit_components) : []
        end
      end

      # recorte do produto do alvo (guardado como asset "recorte": as artes são redesenhadas a partir dele ao editar)
      def cutout_for(t)
        @cutouts[t[:key]] ||= @tools.cutout(t[:src].refs.first.data)
      end

      def recorte_asset(t)
        png = cutout_for(t)
        rec = @product.assets.find_or_initialize_by(kind: "recorte", variation_key: t[:key])
        rec.update!(mime: "image/png", data: png, origin: "recorte", name: "recorte#{t[:key] ? "-#{t[:key]}" : ''}.png", position: 0) if rec.new_record? || rec.data != png
        rec
      end

      def white(t)
        jpg = @tools.white(cutout_for(t))
        motivo = t[:src].kit ? "montagem dos recortes reais dos componentes (nada foi desenhado)" : "recorte da foto real (o produto não foi alterado)"
        save(t, jpg, "image/jpeg", origin: "recorte", check: { "aprovada" => true, "motivo" => motivo }, source_id: t[:src].refs.first.id)
      end

      def white_extra(t)
        jpg = @tools.white(@tools.cutout(t[:ref].data))
        save(t, jpg, "image/jpeg", origin: "recorte", check: { "aprovada" => true, "motivo" => "recorte da foto real (o produto não foi alterado)" }, source_id: t[:ref].id)
      end

      def art(t)
        rec = recorte_asset(t)
        jpg, accent = @tools.art(rec.data, { kind: "lista", title: t[:art]["titulo"], lines: t[:art]["linhas"], accent: accent })
        @accent ||= accent
        progress(accent: accent) unless @product.images_job["accent"]
        save(t, jpg, "image/jpeg", origin: "arte", source_id: rec.id,
                                   check: { "aprovada" => true, "motivo" => "texto escrito pelo Lunna com dados da ficha; confira e edite se quiser",
                                            "arte" => t[:art].merge("tipo" => t[:art_key], "rotulo" => ArtText::ARTS.dig(t[:art_key], :label)) })
      end

      # mesma cor de destaque em todas as artes do produto (identidade da galeria)
      def accent = @accent || @product.images_job["accent"]

      def art_texts(keys)
        needs_ai = (keys & ArtText::AI_ARTS).any?
        result = ArtText.new(@product, router: needs_ai ? router : nil, model: @config.text_model).call(keys)
        if needs_ai
          record("texto", { key: nil, scene: "artes" }, 1, model: @config.text_model, status: "conferida", cost: result.cost)
          add_cost(result.cost)
        end
        result.warnings.each { |w| warn!(w) }
        result.arts
      end

      def scene(t)
        refs = t[:src].refs.first(MAX_REFS)
        variation = @product.variations.find { |v| v["key"] == t[:key] }
        prompt = Gallery.prompt(@product, t[:scene], variation: variation, kit: t[:src].kit)
        router # sem chave: para aqui, antes de registrar qualquer geração
        2.times do |i|
          attempt = i + 1
          gen = record("cena", t, attempt, model: @config.image_model)
          bytes, mime, cost = begin
            router.image(@config.image_model, prompt, refs.map(&:data_url))
          rescue OpenRouter::Error => e
            gen.update!(status: "falhou", error: e.message.first(250), cost_usd: e.cost)
            raise if attempt == 2

            next
          end
          gen.update!(cost_usd: cost)
          add_cost(cost)
          result = checker.call(refs.first, bytes, mime, color: Gallery.color_product?(@product))
          record("conferencia", t, attempt, model: @config.check_model, status: "conferida", cost: result.cost)
          add_cost(result.cost)
          if result.approved || attempt == 2
            asset = save(t, bytes, mime, origin: "ia", check: result.check.merge("tentativa" => attempt), source_id: refs.first.id)
            gen.update!(status: result.approved ? "gerada" : "reprovada", asset_id: asset.id)
            return
          end
          gen.update!(status: "descartada", error: result.check["motivo"].to_s.first(250))
        end
      end

      def save(t, bytes, mime, origin:, check:, source_id: nil)
        bytes, mime = Erp::ImageOptimizer.call(bytes, mime) if origin == "ia" # até 1.600 px, como as importadas
        old = t[:replace] || @product.assets.where(kind: "foto", variation_key: t[:key], scene: t[:scene], review_status: %w[pendente reprovada]).first
        position = old&.position || (@product.assets.where(kind: "foto").maximum(:position).to_i + 1)
        old&.destroy!
        @product.assets.create!(kind: "foto", origin: origin, review_status: "pendente", scene: t[:scene], variation_key: t[:key],
                                source_asset_id: source_id, check: check, mime: mime, data: bytes,
                                name: "#{t[:scene]}#{t[:key] ? "-#{t[:key]}" : ''}.#{mime.split('/').last}", position: position)
      end

      def record(purpose, t, attempt, model:, status: "gerada", cost: nil)
        CatalogImageGeneration.create!(company: @product.company, user: @user, catalog_product: @product, variation_key: t[:key],
                                       purpose: purpose, scene: t[:scene], model: model, key_source: @config.key_source,
                                       status: status, attempt: attempt, cost_usd: cost)
      end

      def add_cost(cost)
        return unless cost

        job = @product.reload.images_job
        @product.update_columns(images_job: job.merge("cost_usd" => (job["cost_usd"].to_f + cost).round(6)))
      end

      def warn!(msg)
        job = @product.reload.images_job
        @product.update_columns(images_job: job.merge("warnings" => (Array(job["warnings"]) + [ msg ]).uniq))
      end

      def progress(**attrs)
        @product.update_columns(images_job: @product.reload.images_job.merge(attrs.transform_keys(&:to_s)), updated_at: Time.current)
      end

      def kit_source = @kit_source ||= KitSource.new(@product.company)
      def router = @router ||= OpenRouter.new(@config.key)
      def checker = @checker ||= Checker.new(router, @config.check_model, tools: @tools)
    end
  end
end
