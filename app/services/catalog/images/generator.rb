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
      MAX_REFS = 6 # todas as fotos de uma variação (antes 3, 18/12/2026)
      # tarefas que pedem imagem à IA (gastam créditos; 22/12/2026). A arte no molde do Lunna (art3) só gasta quando é a
      # de pessoa e a foto da pessoa é gerada (paid_image dentro de person_photo).
      PAID_KINDS = %i[scene art_ai].freeze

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
        @parts = {}
        @points = {}
      end

      # options: "white" (bool), "arts" ([chaves]), "scenes" ([chaves]), "variation_keys" ([nil = produto, chaves]),
      #          "asset_id" (gerar de novo uma foto: mesma cena e variação)
      def call(options)
        opts = options.to_h.stringify_keys
        progress(state: "running", total: 0, done: 0, message: nil, warnings: [], started_at: Time.current.iso8601, cost_usd: 0)
        tasks = opts["asset_id"] ? regenerate_tasks(opts["asset_id"], avoid: opts["avoid"] == true || opts["avoid"] == "true", note: opts["note"]) : (opts["plan"] ? plan_tasks(opts["sample_key"]) : tasks_for(opts))
        raise Config::Error, "Nada para gerar: anexe a foto real do produto (ou da variação) e escolha capa, artes ou cenas." if tasks.empty?

        progress(total: tasks.size)
        tasks.each_with_index do |t, i|
          if PAID_KINDS.include?(t[:kind]) && !credits_left?
            warn!("Os créditos para imagens com IA acabaram: faltaram #{tasks.size - i} imagens. Compre créditos e use \"Gerar o que falta\".")
            break
          end
          if (t[:kind] == :scene || (t[:kind] == :art_ai && opts["plan"])) && @config.remaining_today <= 0
            falta = opts["plan"] ? " Faltaram #{tasks.size - i} imagens: use \"Gerar o que falta\", que o que já está pronto não é refeito." : ""
            warn!("Limite diário de cenas desta conta atingido; continue amanhã.#{falta}")
            break
          end

          progress(current: task_label(t)) if opts["plan"]
          send(t[:kind], t)
          progress(done: i + 1)
        end
        progress(state: "done", finished_at: Time.current.iso8601)
      rescue Credits::Insufficient => e
        warn!(e.message)
        progress(state: "done", finished_at: Time.current.iso8601)
      rescue Config::Error, Tools::Error, OpenRouter::Error => e
        progress(state: "failed", message: e.message, finished_at: Time.current.iso8601)
      end

      private

      def plan = @plan ||= VariationPlan.new(@product)

      def task_label(t) = [ t[:key] ? plan.label(t[:key]) : "Em comum", Gallery.label(t[:scene]).sub(/\AArte · .*/, "Arte com texto") ].join(" · ")

      # Imagens próprias por variação (18/12/2026): só o que falta da galeria planejada (VariationPlan)
      def plan_tasks(sample_key = nil)
        sources = Hash.new { |h, k| h[k] = source_for(k) }
        common_src = -> { @common_src ||= common_source }
        list = plan.pending(sample: sample_key.presence).filter_map do |it|
          src = it.key ? sources[it.key] : common_src.call
          src && { kind: :scene, key: it.key, scene: it.scene, src: src, position: it.position, common: it.key.nil? }
        end
        qty = sample_key.present? ? 0 : plan.arts_pending
        return list unless qty.positive? && (src = common_src.call)

        at = list.index { |t| t[:key] } || list.size
        list.insert(at, *plan_arts(src, qty))
      end

      def plan_arts(src, qty)
        used = @product.assets.where(kind: "foto", variation_key: nil).where("scene LIKE 'arte\\_%'").reorder(nil).pluck(:scene).map { |s| s.split("_").last.to_i }
        first = used.any? ? used.max + 1 : 0
        pages = v3_plan(src, nil, ArtText::ARTS.keys, qty).reject { |pg| pg["template"] == "person" }.first(qty)
        warn!("O diretor de arte projetou #{pages.size} de #{qty} artes com texto com os dados da ficha.") if pages.size < qty
        pages.each_with_index.map do |pg, i|
          { kind: :art_ai, key: nil, scene: "arte_#{pg['template']}_#{first + i}", src: src, page: pg, review: true, position: plan.arts_position + i }
        end
      rescue Config::Error, OpenRouter::Error => e
        warn!("As artes com texto ficaram de fora: #{e.message}")
        []
      end

      def tasks_for(opts)
        keys = opts.key?("variation_keys") ? Array(opts["variation_keys"]) : [ nil ] + @product.variations.map { |v| v["key"] }
        scenes = Array(opts["scenes"] || Gallery::DEFAULT_SCENES) & Gallery::SCENES.keys
        art_keys = Array(opts["arts"]) & ArtText::ARTS.keys
        @use_scenery = opts.fetch("cenario", true)
        # artes v3 (padrão): o diretor de arte projeta a galeria uma vez; cada alvo (produto/variação) recebe as páginas
        director = art_keys.any? && opts.fetch("diretor", true)
        @people = ActiveModel::Type::Boolean.new.cast(opts["pessoas"]) == true # artes com pessoa (aprovado em 30/11/2026)
        @v3_pages = nil
        @v3_first = nil
        keys.flat_map do |key|
          src = key.nil? && opts["single"] ? common_source : source_for(key)
          next [] unless src

          # textos por alvo: cada variação (ou kit da variação) com os dados e a voltagem/cor dela (artes v2)
          texts = art_keys.any? && !director ? art_texts(art_keys, key) : {}
          white_ai = scenes & Gallery::WHITE_SCENES
          recorte = opts.fetch("white", false) ? 1 + (src.kit ? 0 : src.refs[1..Gallery::MAX_WHITE_EXTRA].to_a.size) : 0
          art_room = Gallery::MAX_GALLERY - scenes.size - recorte
          if director && art_room < 1
            warn!("As artes com texto ficaram de fora: capa, fundo branco e cenas já somam #{Gallery::MAX_GALLERY} fotos (o limite do Mercado Livre).")
          elsif director
            @v3_first ||= key.nil? ? :produto : key
            qty = [ (opts["artes_qtd"] || 6).to_i, art_room ].min
            pages = v3_plan(src, key, art_keys, qty)
            first = (@v3_first == :produto ? nil : @v3_first) == key
            pages.each_with_index do |pg, i|
              next if %w[compare person].include?(pg["template"]) && !first # comparação e pessoa: só na galeria do produto

              texts["v3_#{i}"] = pg.merge("review" => first)
            end
          end

          list = []
          # capa e fundo branco gerados pela IA primeiro (ordem da galeria), depois as artes e as outras cenas
          list += white_ai.map { |s| { kind: :scene, key: key, scene: s, src: src } }
          if opts.fetch("white", false)
            list << { kind: :white, key: key, scene: "capa", src: src }
            src.refs[1..Gallery::MAX_WHITE_EXTRA].to_a.each { |r| list << { kind: :white_extra, key: key, scene: "branco", src: src, ref: r } } unless src.kit
          end
          ai_arts = opts.fetch("artes_ia", true) && ActiveModel::Type::Boolean.new.cast(opts.fetch("artes_ia", true))
          texts.each do |k, art|
            list << (k.start_with?("v3_") ? { kind: ai_arts && art["template"] != "person" ? :art_ai : :art3, key: key, scene: "arte_#{art['template']}_#{k.delete_prefix('v3_')}", src: src, page: art.except("review"), review: art["review"] } :
                                            { kind: :art, key: key, scene: "arte_#{k}", src: src, art: art, art_key: k })
          end
          list += (scenes - white_ai).map { |s| { kind: :scene, key: key, scene: s, src: src } }
          if list.size > Gallery::MAX_GALLERY
            # acima do limite saem primeiro as artes (do fim para o começo); capa, fundo branco e cenas ficam
            extra = list.size - Gallery::MAX_GALLERY
            out = list.each_index.select { |i| %i[art art3 art_ai].include?(list[i][:kind]) }.last(extra)
            out += list.each_index.reject { |i| out.include?(i) }.last(extra - out.size) if out.size < extra
            names = out.map { |i| list[i][:kind].to_s.start_with?("art") ? "arte" : list[i][:scene] }.tally.map { |n, c| "#{c} #{n}" }.join(", ")
            warn!("O Mercado Livre aceita até #{Gallery::MAX_GALLERY} fotos por anúncio: ficaram de fora #{names}.")
            list = list.reject.with_index { |_, i| out.include?(i) }
          end
          list
        end
      end

      # avoid (14/12/2026, "Reprovar e gerar nova"): a proposta da imagem reprovada, para a nova fugir dela
      def regenerate_tasks(asset_id, avoid: false, note: nil)
        a = @product.assets.find(asset_id)
        avoid_text = avoid ? avoid_for(a) : nil
        note = note.to_s.squish.first(500).presence
        src = (a.variation_key ? source_for(a.variation_key) : common_source) or raise Config::Error, "Sem foto real para gerar de novo."

        case a.scene
        when "capa" then [ { kind: :white, key: a.variation_key, scene: "capa", src: src, replace: a } ]
        when "branco" then [ { kind: :white_extra, key: a.variation_key, scene: "branco", src: src, replace: a,
                               ref: src.refs.find { |r| r.id == a.source_asset_id } || src.refs.first } ]
        when /\Aarte_/
          if a.check.dig("arte", "versao") == "ia"
            arte = a.check["arte"]
            others = ArtAi::APPROACHES.keys - [ arte["abordagem"] ]
            [ { kind: :art_ai, key: a.variation_key, scene: a.scene, src: src, page: arte.except("versao", "abordagem", "itens", "titulo", "apoio"),
                replace: a, avoid: avoid_text, note: note, approach: avoid ? (others - [ "medidas" ]).sample : arte["abordagem"] } ]
          elsif a.check.dig("arte", "versao") == 3
            [ { kind: :art3, key: a.variation_key, scene: a.scene, src: src, page: a.check["arte"].except("versao", "itens", "titulo", "apoio"), review: true, replace: a } ]
          else
            [ { kind: :art, key: a.variation_key, scene: a.scene, src: src, art: a.check["arte"], art_key: a.scene.delete_prefix("arte_"), replace: a } ]
          end
        else [ { kind: :scene, key: a.variation_key, scene: a.scene, src: src, replace: a, avoid: [ avoid_text, note && "pedido do vendedor: #{note}" ].compact.join(". ").presence } ]
        end.map { |t| avoid && t[:page] ? t.merge(page: other_style(t[:page])) : t }
      end

      # o que a imagem reprovada propunha (cena: a direção sorteada; arte: molde e estilo), em poucas palavras
      def avoid_for(asset)
        if asset.check.is_a?(Hash) && asset.check["arte"].is_a?(Hash)
          arte = asset.check["arte"]
          "arte no molde #{arte['template']}, estilo #{arte['style'] || 'padrão'}, título \"#{arte['title']}\""
        else
          [ Gallery.label(asset.scene), asset.check.to_h["direcao"], asset.check.to_h["evitar"] ].compact_blank.join("; ").presence
        end
      end

      # arte gerada de novo depois de reprovada: outro estilo visual (e, se der, outra disposição)
      def other_style(page)
        styles = ArtRender::STYLES
        current = page["style"].presence || styles.first
        page.merge("style" => (styles - [ current ]).sample, "flip" => !page["flip"])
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

          cuts = parts.map { |p| { png: @tools.cutout(p.photo), qty: p.qty, scale: p.scale, label: p.name, sku: p.sku } }
          @parts[key] = cuts
          png = @tools.compose(cuts)
          @cutouts[key] = png
          montage = RefImage.new(nil, @tools.white(png), "image/jpeg")
          return Source.new(key: key, kit: true, refs: [ montage ] + parts.map { |p| RefImage.new(nil, p.photo, p.mime) })
        end
        own.any? ? Source.new(key: key, kit: false, refs: own) : nil
      end

      # imagens iguais em todas as variações: as fotos gerais do produto; sem elas, as da primeira variação que tiver
      def common_source
        source_for(nil) || begin
          first = @product.assets.where(kind: "referencia").where.not(variation_key: nil).pick(:variation_key)
          first ? source_for(first) : @product.variations.lazy.filter_map { |v| source_for(v["key"]) }.first
        end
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
        @cutouts[t[:key]] ||= begin
          stored = @product.assets.find_by(kind: "recorte", variation_key: t[:key], name: "recorte#{t[:key] ? "-#{t[:key]}" : ''}.png")
          stored && !t[:src].kit && stored.source_asset_id == t[:src].refs.first.id ? stored.data : @tools.cutout(t[:src].refs.first.data)
        end
      end

      def recorte_asset(t)
        png = cutout_for(t)
        rec = @product.assets.find_or_initialize_by(kind: "recorte", variation_key: t[:key], name: "recorte#{t[:key] ? "-#{t[:key]}" : ''}.png")
        rec.update!(mime: "image/png", data: png, origin: "recorte", position: 0, source_asset_id: t[:src].refs.first.id) if rec.new_record? || rec.data != png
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
        arte = normalize_art(t[:art])
        parts = t[:art_key] == "acompanha" ? part_assets(t) : []
        arte["pontos"] ||= points_for(t, rec, arte) if t[:art_key] == "beneficio"
        jpg, color, problems = ArtRender.call(rec.data, arte, t[:art_key], accent: accent, background: scenery, parts: parts, tools: @tools)
        @accent ||= color
        progress(accent: color) unless @product.images_job["accent"]
        arte = arte.merge("tipo" => t[:art_key], "rotulo" => ArtText::ARTS.dig(t[:art_key], :label), "partes" => parts.map(&:id))
        motivo = problems.any? ? "conferência da arte: #{problems.join('; ')}" : "texto escrito pelo Lunna com dados da ficha; confira e edite se quiser"
        save(t, jpg, "image/jpeg", origin: "arte", source_id: rec.id, check: { "aprovada" => problems.empty?, "motivo" => motivo, "problemas" => problems, "arte" => arte })
      end

      # arte gravada no formato antigo (linhas) vira o novo (itens)
      def normalize_art(arte)
        arte = arte.to_h.deep_dup
        arte["itens"] ||= Array(arte.delete("linhas")).map { |l| { "texto" => l, "detalhe" => "", "icone" => "check" } }
        arte["apoio"] ||= ""
        arte
      end

      # componentes do kit recortados (guardados para redesenhar a arte "o que acompanha" ao editar o texto)
      def part_assets(t)
        Array(@parts[t[:key]]).map do |pt|
          a = @product.assets.find_or_initialize_by(kind: "recorte", variation_key: t[:key], name: "componente: #{pt[:label]}".first(120))
          a.update!(mime: "image/png", data: pt[:png], origin: "recorte", position: 0, check: { "qtd" => pt[:qty], "sku" => pt[:sku] })
          a
        end
      end

      # Cenário das artes: um só por produto (identidade da galeria), gerado sem produto e sem texto, com área livre;
      # guardado como asset "fundo". Sem ele (desligado ou falha), a arte usa um fundo em degradê da cor do produto.
      def scenery
        return nil unless @use_scenery.nil? || @use_scenery

        @scenery ||= @product.assets.find_by(kind: "fundo", name: "cenario-das-artes")&.data || begin
          prompt = "Fotografia publicitária quadrada, fotorrealista, do ambiente onde se usa este produto no dia a dia " \
                   "(#{[ @product.name, @product.category ].compact_blank.join(' · ')}). A superfície em primeiro plano fica VAZIA e " \
                   "ocupa a metade de baixo da imagem, como área livre para colocar um produto. Fundo bem desfocado, luz natural " \
                   "suave, tons claros e neutros. Sem produtos, sem pessoas, sem texto, sem logotipos."
          gen = record("cena", { key: nil, scene: "fundo" }, 1, model: @config.background_model)
          bytes, mime, cost = router.image(@config.background_model, prompt, [])
          gen.update!(cost_usd: cost)
          add_cost(cost)
          @product.assets.create!(kind: "fundo", mime: mime, data: bytes, origin: "ia", name: "cenario-das-artes", position: 0)
          bytes
        end
      rescue OpenRouter::Error => e
        warn!("O cenário das artes não foi gerado (#{e.message}); as artes usaram fundo liso.")
        @use_scenery = false
        nil
      end

      # Onde fica cada característica no produto (pontas das chamadas). Sem resposta, as chamadas apontam para as laterais.
      def points_for(t, rec, arte)
        return @points[t[:key]] if @points.key?(t[:key])

        q = "A imagem mostra um produto recortado. Para cada característica abaixo, diga onde ela fica no produto, como " \
            "ponto [x, y] de 0 a 1000 (x da esquerda, y de cima), ou null se não der para ver. Responda só JSON: " \
            "{\"pontos\": [[x, y] ou null, ...]} na mesma ordem.\n" + arte["itens"].each_with_index.map { |i, n| "#{n + 1}. #{i['texto']} — #{i['detalhe']}" }.join("\n")
        data, cost = router.json(@config.locate_model, q, [ "data:image/png;base64,#{Base64.strict_encode64(rec.data)}" ], max_tokens: 400)
        record("texto", { key: t[:key], scene: "chamadas" }, 1, model: @config.locate_model, status: "conferida", cost: cost)
        add_cost(cost)
        @points[t[:key]] = Array(data["pontos"]).map { |pt| pt.is_a?(Array) && pt.size == 2 && pt.all? { |v| v.is_a?(Numeric) && v.between?(0, 1000) } ? pt : nil }
      rescue OpenRouter::Error
        @points[t[:key]] = []
      end

      # mesma cor de destaque em todas as artes do produto (identidade da galeria)
      def accent = @accent || @product.images_job["accent"]

      # ---------- artes v3: diretor de arte (Sonnet) + moldes do bin/catalog_art3.py + revisão visual (até 2 voltas)
      V3_REVIEW_ROUNDS = 2
      # o motivo real quando o diretor de arte não devolve nenhuma arte (14/12/2026)
      DIRECTOR_FAILURES = {
        cortada: "O diretor de arte respondeu longo demais e a resposta veio cortada, mesmo na 2ª tentativa. Marque menos artes com texto e tente de novo.",
        vazia: "O diretor de arte não respondeu com um projeto de artes (resposta vazia ou fora do formato). Tente de novo; se repetir, desmarque as artes com texto para gerar as outras imagens.",
        descartadas: "O diretor de arte propôs artes, mas todas foram descartadas por usar dados que não estão confirmados no cadastro. Complete a ficha técnica (medidas, material, quantidade) ou desmarque as artes com texto."
      }.freeze

      def v3_plan(src, key, topics, qty)
        return @v3_pages if @v3_pages

        variation = key && @product.variations.find { |v| v["key"] == key }
        items = Array(@parts[key]).map { |pt| { sku: pt[:sku], name: pt[:label], qty: pt[:qty] } }
        corpus = ArtText.new(@product, variation: variation, kit_items: items).corpus
        corpus = "#{corpus}\nORIENTAÇÕES DO VENDEDOR PARA AS IMAGENS (siga no projeto de cada arte): #{guidance}" if guidance
        with_photo = @product.variations.select { |v| @product.assets.where(kind: "referencia", variation_key: v["key"]).exists? || kit_components(v["key"]).any? }
        @director = ArtDirector.new(@product, router: router, model: @config.check_model, corpus: corpus, kit: src.kit, people: @people,
                                    variations: with_photo.map { |v| { key: v["key"], label: v["attrs"].to_h.values.join(" / ") } })
        @v3_cutout = art_cutout_asset({ key: key, src: src }).data
        @v3_thumb = @tools.thumb(@v3_cutout)
        result = @director.plan(@v3_thumb, topics: topics.map { |t| ArtText::ARTS.dig(t, :label) }.compact, count: (qty || 6).to_i.clamp(1, 8))
        record("texto", { key: key, scene: "diretor" }, 1, model: @config.check_model, status: "conferida", cost: result.cost)
        add_cost(result.cost)
        result.warnings.each { |w| warn!(w) }
        raise Config::Error, DIRECTOR_FAILURES.fetch(result.failure, DIRECTOR_FAILURES[:vazia]) if result.pages.empty?

        @v3_palette = @tools.palette(@v3_cutout)
        progress(palette3: @v3_palette)
        # cada arte da galeria num estilo diferente (mesma identidade: fonte e paleta do produto), começando num sorteado
        start = rand(ArtRender::STYLES.size)
        @v3_pages = result.pages.each_with_index.map do |pg, i|
          locate_parts(pg.merge("style" => pg["style"].presence || ArtRender::STYLES[(start + i) % ArtRender::STYLES.size],
                                "flip" => pg.key?("flip") ? pg["flip"] : i.odd?), key)
        end
      end

      # caixas das partes citadas em chamadas/lupas (uma chamada de visão para a galeria)
      def locate_parts(pg, key)
        parts = (pg["callouts"].to_a + pg["zooms"].to_a).map { |x| x["part"] }
        return pg if parts.empty?

        @located ||= {}
        missing = parts - @located.keys
        if missing.any?
          boxes, cost = Locator.call(router, @config.locate_model, @v3_thumb || @tools.thumb(@v3_cutout), missing)
          record("texto", { key: key, scene: "localizar" }, 1, model: @config.locate_model, status: "conferida", cost: cost)
          add_cost(cost)
          missing.each { |m| @located[m] = boxes[m] }
        end
        pg.merge("locate" => parts.to_h { |pt| [ pt, @located[pt] ] })
      end

      def v3_spec(page, t)
        spec = page.except("locate", "review").deep_dup
        loc = page["locate"].to_h
        spec["callouts"] = Array(spec["callouts"]).map { |c| (b = loc[c["part"]]) ? c.merge("point" => [ (b[0] + b[2]) / 2, (b[1] + b[3]) / 2 ]) : c }
        spec["zooms"] = Array(spec["zooms"]).filter_map { |z| (b = loc[z["part"]]) ? z.merge("box" => b) : nil }
        spec["compare"] = Array(spec["compare"]).filter_map do |cmp|
          rec = variation_cutout(cmp["variation_key"]) or next
          v = @product.variations.find { |x| x["key"] == cmp["variation_key"] }
          { "png_bytes" => rec.data, "name" => v ? v["attrs"].to_h.map { |k, val| "#{k} #{val}" }.join(" · ") : cmp["variation_key"], "items" => cmp["items"] }
        end
        spec["parts"] = Array(@parts[t[:key]]).map { |pt| { "png_bytes" => pt[:png], "label" => pt[:label], "qty" => pt[:qty] } } if page["template"] == "whats_in"
        variation = t[:key] && @product.variations.find { |v| v["key"] == t[:key] }
        spec["badge"] = variation["attrs"].to_h.map { |k, v| "#{k} #{v}" }.join(" · ") if variation
        spec["palette"] = @v3_palette || @product.images_job["palette3"]
        if page["template"] == "person"
          photo = @product.assets.find_by(id: page["photo_asset_id"])
          spec["photo_bytes"] = photo&.data
          spec["person_kind"] = page.dig("person", "kind")
          spec["labels"] = page.dig("person", "labels")
          spec["ilustrativa"] = "Imagem ilustrativa"
        end
        spec.compact
      end

      def variation_cutout(key)
        rec = @product.assets.find_by(kind: "recorte", variation_key: key, name: "recorte-arte-#{key}.png")
        return rec if rec

        src = source_for(key) or return nil
        art_cutout_asset({ key: key, src: src })
      end

      # recorte usado nas artes: produto fino e inclinado na foto fica de pé (menos espaço vazio; caixas das partes medidas
      # nele); guardado à parte para a edição de texto redesenhar igual
      def art_cutout_asset(t)
        name = "recorte-arte#{t[:key] ? "-#{t[:key]}" : ''}.png"
        rec = @product.assets.find_by(kind: "recorte", variation_key: t[:key], name: name)
        src_id = t[:src].refs.first.id
        return rec if rec && rec.source_asset_id == src_id && src_id

        png = @tools.straighten(cutout_for(t))
        rec ||= @product.assets.new(kind: "recorte", variation_key: t[:key], name: name)
        rec.update!(mime: "image/png", data: png, origin: "recorte", position: 0, source_asset_id: src_id)
        rec
      end

      # Arte com pessoa (molde "person"): a IA de imagem (Gemini 3 Pro Image) gera a pessoa/cena; se o produto aparece na
      # mão, as fotos reais vão como referência e a conferência de fidelidade tem de aprovar (2 tentativas); reprovado,
      # gera a cena sem o produto e o produto real entra recortado na arte. Conta no limite diário de cenas.
      def person_photo(t, page)
        pr = page["person"]
        if @config.remaining_today <= 0
          warn!("Limite diário de cenas atingido: a arte com pessoa ficou de fora.")
          return nil
        end

        router
        attempts = pr["shows_product"] ? [ true, false ] : [ false ] # 1 tentativa com o produto; reprovada, cena sem ele + produto real
        attempts.each_with_index do |with_product, i|
          prompt = (with_product ? Fidelity::HEAD : "") + person_prompt(pr, with_product) + guidance_line + (with_product ? "\n#{Fidelity::TAIL}" : "")
          refs = with_product ? t[:src].refs.first(MAX_REFS).map(&:data_url) : []
          gen = record("cena", { key: t[:key], scene: "arte_pessoa" }, i + 1, model: @config.image_model)
          bytes, mime, cost = begin
            paid_image(gen, t) { router.image(@config.image_model, prompt, refs) }
          rescue OpenRouter::Error => e
            gen.update!(status: "falhou", error: e.message.first(250), cost_usd: e.cost)
            next
          end
          gen.update!(cost_usd: cost)
          add_cost(cost)
          if with_product
            result = checker.call(t[:src].refs.first, bytes, mime, color: Gallery.color_product?(@product))
            record("conferencia", { key: t[:key], scene: "arte_pessoa" }, i + 1, model: @config.check_model, status: "conferida", cost: result.cost)
            add_cost(result.cost)
            unless result.approved
              gen.update!(status: "descartada", error: result.check["motivo"].to_s.first(250))
              next
            end
          end
          gen.update!(status: "gerada")
          return { bytes: bytes, mime: mime, with_product: with_product, generation: gen }
        end
        warn!("A arte com pessoa não foi gerada (a IA não devolveu uma imagem aprovada).")
        nil
      end

      def person_prompt(pr, with_product)
        base = "Fotografia publicitária fotorrealista, vertical, para anúncio de marketplace: #{pr['scene']}. " \
               "Pessoa adulta comum, natural, gerada por IA (nunca uma pessoa famosa ou real), pele e mãos realistas, " \
               "luz suave de estúdio. Sem nenhum texto, logotipo extra, marca d'água ou moldura."
        if pr["kind"] == "antes_depois"
          "#{base} A imagem é dividida ao meio na vertical, mesma pessoa e mesmo enquadramento: metade esquerda sem o " \
            "resultado, metade direita com o resultado do produto (#{@product.name}), diferença realista e discreta."
        elsif with_product
          "#{base} A pessoa usa/segura o produto das fotos anexadas, que deve ficar IDÊNTICO às fotos (formato, cores, " \
            "textos, logotipos, peças), visível e nítido."
        else
          "#{base} O produto NÃO aparece na imagem (ele será colocado depois); deixe a pessoa em pose natural de uso."
        end
      end

      # Arte composta pela IA de imagem com o texto exato (ArtAi). Conferência do texto e do produto; reprovada duas vezes,
      # cai no molde desenhado pelo Lunna (art3), para a galeria não ficar sem a página.
      def art_ai(t)
        page = t[:page]
        idx = t[:scene].to_s.split("_").last.to_i
        approach = t[:approach] || ArtAi.approach_for(page, idx)
        refs = t[:src].refs.first(MAX_REFS)
        expected = ArtAi.texts(page)
        router
        2.times do |i|
          attempt = i + 1
          note = [ t[:avoid] && "evite: #{t[:avoid]}", t[:note], guidance && "orientações gerais do vendedor: #{guidance}" ].compact_blank.join(". ").presence
          person = next_person
          prompt = ArtAi.prompt(@product, page, approach, kit: t[:src].kit, note: note, person: person)
          gen = record("cena", t, attempt, model: @config.image_model)
          bytes, mime, cost = begin
            paid_image(gen, t) { router.image(@config.image_model, prompt, refs.map(&:data_url)) }
          rescue OpenRouter::Error => e
            gen.update!(status: "falhou", error: e.message.first(250), cost_usd: e.cost)
            next
          end
          gen.update!(cost_usd: cost)
          add_cost(cost)
          text_ok, text_check, c1 = ArtAi.check_texts(router, @config.check_model, bytes, mime, expected)
          add_cost(c1)
          result = checker.call(refs.first, bytes, mime, color: Gallery.color_product?(@product))
          record("conferencia", t, attempt, model: @config.check_model, status: "conferida", cost: result.cost.to_f + c1.to_f)
          add_cost(result.cost)
          if text_ok && result.approved
            arte = page.merge("versao" => "ia", "abordagem" => approach, "pessoa" => person).merge(ArtRender.v3_editable(page))
            asset = save(t, bytes, mime, origin: "arte", source_id: refs.first.id,
                                         check: result.check.merge("textos" => text_check, "arte" => arte, "tentativa" => attempt))
            gen.update!(status: "gerada", asset_id: asset.id)
            return
          end
          gen.update!(status: "descartada", error: [ (text_ok ? nil : "texto: #{text_check['motivo']}"), (result.approved ? nil : result.check["motivo"]) ].compact.join("; ").first(250))
        end
        warn!("Uma arte não saiu como pedido pela IA (texto ou produto); foi feita no molde do Lunna.")
        art3(t.merge(page: page, review: false))
      end

      # uma pessoa diferente a cada imagem desta galeria
      # (inclui as pessoas das fotos que já estão na galeria, para o "Excluir e gerar nova" também trocar de pessoa)
      # Orientações do vendedor para todas as imagens (18/12/2026), somadas a cada prompt de imagem gerada pela IA.
      def guidance = @product.images_guidance.to_s.squish.first(1000).presence
      def guidance_line = guidance ? "\nOrientações do vendedor para todas as imagens (siga, sem contrariar as regras acima sobre o produto): #{guidance}" : ""

      def next_person(note: nil)
        @people_used ||= @product.assets.where(kind: "foto").filter_map { |a| a.check.to_h["pessoa"] || a.check.to_h.dig("arte", "pessoa") }
        Gallery.person(@people_used, from: note ? Gallery::ADULTS : Gallery::PEOPLE).tap { |p| @people_used << p }
      end

      def art3(t)
        rec = art_cutout_asset(t)
        @v3_revised ||= {}
        idx = t[:scene].to_s.split("_").last
        page = t[:review] ? t[:page] : (@v3_revised[idx] || t[:page])
        if page["template"] == "person"
          photo = page["photo_asset_id"] && @product.assets.find_by(id: page["photo_asset_id"])
          unless photo
            got = person_photo(t, page) or return
            photo = @product.assets.create!(kind: "fundo", mime: got[:mime], data: got[:bytes], origin: "ia", position: 0,
                                            name: "pessoa-#{t[:scene]}#{t[:key] ? "-#{t[:key]}" : ''}")
            page = page.merge("photo_asset_id" => photo.id, "inset" => !got[:with_product])
          end
        end
        jpg, _, problems = @tools.art3(rec.data, v3_spec(page, t))
        reviews = []
        if t[:review] && @director && page["template"] != "person"
          V3_REVIEW_ROUNDS.times do
            revised, motivos, cost = @director.review(page.except("locate"), @tools.thumb(jpg, 900), problems)
            record("texto", { key: t[:key], scene: "revisao" }, 1, model: @config.check_model, status: "conferida", cost: cost)
            add_cost(cost)
            break unless revised

            reviews << motivos
            page = locate_parts(revised, t[:key])
            jpg, _, problems = @tools.art3(rec.data, v3_spec(page, t))
          end
        end
        @v3_revised[idx] = page if t[:review]
        arte = page.merge("versao" => 3).merge(ArtRender.v3_editable(page))
        motivo = problems.any? ? "conferência da arte: #{problems.join('; ')}" : "projeto do diretor de arte com dados da ficha; texto desenhado pelo Lunna"
        save(t, jpg, "image/jpeg", origin: "arte", source_id: rec.id,
                                   check: { "aprovada" => problems.empty?, "motivo" => motivo, "problemas" => problems, "revisoes" => reviews, "arte" => arte })
      end

      def art_texts(keys, key)
        variation = key && @product.variations.find { |v| v["key"] == key }
        items = Array(@parts[key]).map { |pt| { sku: pt[:sku], name: pt[:label], qty: pt[:qty] } }
        needs_ai = (keys & ArtText::AI_ARTS - (items.any? ? [ "acompanha" ] : [])).any?
        result = ArtText.new(@product, router: needs_ai ? router : nil, model: @config.text_model, variation: variation, kit_items: items).call(keys)
        if needs_ai
          record("texto", { key: key, scene: "artes" }, 1, model: @config.text_model, status: "conferida", cost: result.cost)
          add_cost(result.cost)
        end
        label = variation ? " (#{variation['attrs'].to_h.values.join(' / ')})" : ""
        result.warnings.each { |w| warn!(w.sub(":", "#{label}:")) }
        result.arts
      end

      def scene(t)
        refs = t[:src].refs.first(MAX_REFS)
        variation = @product.variations.find { |v| v["key"] == t[:key] }
        base = Gallery.base(t[:scene])
        note = t[:key] && plan.note(t[:key])
        with_person = Gallery::PERSON_SCENES.include?(base)
        person = next_person(note: note)
        person = Gallery.person_for(note, person) if note && with_person
        common = t.fetch(:common) { t[:key].nil? && @product.variations.any? }
        prompt = Gallery.prompt(@product, t[:scene], variation: variation, kit: t[:src].kit, avoid: t[:avoid], person: person, note: note, common: common) + guidance_line
        direction = prompt[/Direção desta imagem: ([^\n]+)/, 1]
        router # sem chave: para aqui, antes de registrar qualquer geração
        wrong = nil
        2.times do |i|
          attempt = i + 1
          gen = record("cena", t, attempt, model: @config.image_model)
          bytes, mime, cost = begin
            paid_image(gen, t) { router.image(@config.image_model, "#{prompt}#{wrong}", refs.map(&:data_url)) }
          rescue OpenRouter::Error => e
            gen.update!(status: "falhou", error: e.message.first(250), cost_usd: e.cost)
            raise if attempt == 2

            next
          end
          gen.update!(cost_usd: cost)
          add_cost(cost)
          result = checker.call(refs.first, bytes, mime, color: Gallery.color_product?(@product) && !(note && with_person), **(note && with_person ? { request: note } : {}))
          record("conferencia", t, attempt, model: @config.check_model, status: "conferida", cost: result.cost)
          add_cost(result.cost)
          if result.approved || attempt == 2
            asset = save(t, bytes, mime, origin: "ia", check: result.check.merge("tentativa" => attempt, "direcao" => direction, "evitar" => t[:avoid], "pessoa" => (person if with_person)).compact,
                                                  source_id: refs.first.id)
            gen.update!(status: result.approved ? "gerada" : "reprovada", asset_id: asset.id)
            return
          end
          gen.update!(status: "descartada", error: result.check["motivo"].to_s.first(250))
          wrong = "\nA tentativa anterior foi REPROVADA por: #{result.check['motivo'].to_s.first(250)}. Corrija isso nesta." if t[:key] && plan.own.any?
        end
      end

      def save(t, bytes, mime, origin:, check:, source_id: nil)
        bytes, mime = Erp::ImageOptimizer.call(bytes, mime) if origin == "ia" # até 1.600 px, como as importadas
        old = t[:replace] || @product.assets.where(kind: "foto", variation_key: t[:key], scene: t[:scene], review_status: %w[pendente reprovada]).first
        position = old&.position || t[:position] || (@product.assets.where(kind: "foto").maximum(:position).to_i + 1)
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

      # Créditos para imagens com IA (22/12/2026): cada imagem gerada gasta 1 crédito, inclusive a reprovada pela conferência
      # e a refeita; falha técnica (a IA não devolveu imagem) devolve. Empresa sem cobrança de créditos não gasta.
      def paid_image(gen, t, &)
        what = [ @product.name.to_s.first(60), task_label(t) ].join(" · ")
        Credits::Ledger.charge(@product.company, description: "Imagem com IA: #{what}", ref: gen, user: @user, &)
      end

      def credits_left? = Credits::Ledger.free?(@product.company) || Credits::Ledger.balance(@product.company).positive?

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
        # beat_at: sinal de vida da geração (a tela trata como parada quando ele envelhece; ver CatalogProductsController)
        @product.update_columns(images_job: @product.reload.images_job.merge(attrs.transform_keys(&:to_s)).merge("beat_at" => Time.current.iso8601),
                                updated_at: Time.current)
      end

      def kit_source = @kit_source ||= KitSource.new(@product.company)
      def router = @router ||= OpenRouter.new(@config.key)
      def checker = @checker ||= Checker.new(router, @config.check_model, tools: @tools)
    end
  end
end
