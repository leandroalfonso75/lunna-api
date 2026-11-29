# Gera as fotos de um produto do "Criar Produto com IA" (29/11/2026) — roda em Catalog::GenerateImagesJob.
#
# Para o produto e para cada variação que tem foto real própria (referência anexada na variação):
#   - capa e outros ângulos em fundo branco: recorte da foto real (Tools), sem IA no produto e sem custo;
#   - cenas (Gallery::SCENES): a IA recebe as fotos reais e monta a cena; cada foto passa pela conferência (Checker).
#     Reprovada na conferência: é refeita UMA vez; se reprovar de novo, fica com o aviso para o usuário decidir.
# Tudo entra como foto "pendente": só vai para a galeria do produto quando o usuário aprova (foto a foto).
# Cada chamada paga fica em CatalogImageGeneration (custo real). Para no limite diário de gerações da conta.
# Nada vai ao marketplace nem ao ERP.
module Catalog
  module Images
    class Generator
      MAX_REFS = 3

      def initialize(product, user:, config: nil, router: nil, tools: Tools)
        @product = product
        @user = user
        @config = config || Config.new(product.company)
        @router = router
        @tools = tools
      end

      # options: "white" (bool), "scenes" ([chaves]), "variation_keys" ([nil = produto, chaves das variações]),
      #          "asset_id" (gerar de novo uma foto: mesma cena e variação)
      def call(options)
        opts = options.to_h.stringify_keys
        tasks = opts["asset_id"] ? regenerate_tasks(opts["asset_id"]) : tasks_for(opts)
        raise Config::Error, "Nada para gerar: anexe a foto real do produto (ou da variação) e escolha capa ou cenas." if tasks.empty?

        progress(state: "running", total: tasks.size, done: 0, message: nil, started_at: Time.current.iso8601, cost_usd: 0)
        tasks.each_with_index do |t, i|
          break progress(message: "Limite diário de fotos geradas desta conta atingido; continue amanhã.") if t[:scene] != "branco" && t[:scene] != "capa" && @config.remaining_today <= 0

          t[:kind] == :white ? white(t) : scene(t)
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
        keys.flat_map do |key|
          refs = refs_for(key)
          next [] if refs.empty?

          list = []
          if opts.fetch("white", true)
            list << { kind: :white, key: key, scene: "capa", ref: refs.first }
            refs[1..Gallery::MAX_WHITE_EXTRA].to_a.each { |r| list << { kind: :white, key: key, scene: "branco", ref: r } }
          end
          list + scenes.map { |s| { kind: :scene, key: key, scene: s, refs: refs.first(MAX_REFS) } }
        end
      end

      def regenerate_tasks(asset_id)
        a = @product.assets.find(asset_id)
        refs = refs_for(a.variation_key)
        raise Config::Error, "Sem foto real para gerar de novo." if refs.empty?

        ref = refs.find { |r| r.id == a.source_asset_id } || refs.first
        a.scene.in?(%w[capa branco]) ? [ { kind: :white, key: a.variation_key, scene: a.scene, ref: ref, replace: a } ] :
                                       [ { kind: :scene, key: a.variation_key, scene: a.scene, refs: refs.first(MAX_REFS), replace: a } ]
      end

      # fotos reais: as referências anexadas no produto (ou na variação)
      def refs_for(key) = @product.assets.where(kind: "referencia", variation_key: key).order(:position, :id).to_a

      def white(t)
        jpg = @tools.white(@tools.cutout(t[:ref].data))
        save(t, jpg, "image/jpeg", origin: "recorte", check: { "aprovada" => true, "motivo" => "recorte da foto real (o produto não foi alterado)" })
      end

      def scene(t)
        variation = @product.variations.find { |v| v["key"] == t[:key] }
        prompt = Gallery.prompt(@product, t[:scene], variation: variation)
        router # sem chave: para aqui, antes de registrar qualquer geração
        2.times do |i|
          attempt = i + 1
          gen = record("cena", t, attempt, model: @config.image_model)
          bytes, mime, cost = begin
            router.image(@config.image_model, prompt, t[:refs].map(&:data_url))
          rescue OpenRouter::Error => e
            gen.update!(status: "falhou", error: e.message.first(250), cost_usd: e.cost)
            raise if attempt == 2

            next
          end
          gen.update!(cost_usd: cost)
          add_cost(cost)
          result = checker.call(t[:refs].first, bytes, mime, color: Gallery.color_product?(@product))
          record("conferencia", t, attempt, model: @config.check_model, status: "conferida", cost: result.cost)
          add_cost(result.cost)
          if result.approved || attempt == 2
            asset = save(t, bytes, mime, origin: "ia", check: result.check.merge("tentativa" => attempt))
            gen.update!(status: result.approved ? "gerada" : "reprovada", asset_id: asset.id)
            return
          end
          gen.update!(status: "descartada", error: result.check["motivo"].to_s.first(250))
        end
      end

      def save(t, bytes, mime, origin:, check:)
        bytes, mime = Erp::ImageOptimizer.call(bytes, mime) if origin == "ia" # até 1.600 px, como as importadas
        old = t[:replace] || @product.assets.where(kind: "foto", variation_key: t[:key], scene: t[:scene], review_status: %w[pendente reprovada]).first
        position = old&.position || (@product.assets.where(kind: "foto").maximum(:position).to_i + 1)
        old&.destroy! unless old&.review_status == "aprovada" && t[:replace].nil?
        @product.assets.create!(kind: "foto", origin: origin, review_status: "pendente", scene: t[:scene], variation_key: t[:key],
                                source_asset_id: (t[:ref] || t[:refs]&.first)&.id, check: check, mime: mime, data: bytes,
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

      def progress(**attrs)
        @product.update_columns(images_job: @product.reload.images_job.merge(attrs.transform_keys(&:to_s)), updated_at: Time.current)
      end

      def router = @router ||= OpenRouter.new(@config.key)
      def checker = @checker ||= Checker.new(router, @config.check_model, tools: @tools)
    end
  end
end
