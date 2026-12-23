require "rails_helper"

# Fotos com IA do "Criar Produto com IA" (29/11/2026). IA e recorte simulados: nenhuma chamada paga nos testes.
RSpec.describe Catalog::Images::Generator do
  let(:company) { create(:company, :with_ai, image_key_source: "company", image_daily_limit: 10) }
  let(:user) { create(:user, :admin, company: company) }
  let(:product) { company.catalog_products.create!(kind: "simple", name: "Escova Rotativa", brand: "Marca X", category: "Escovas") }
  let!(:ref) { product.assets.create!(kind: "referencia", origin: "real", mime: "image/png", data: "REAL", position: 1) }

  let(:tools) do
    Module.new do
      def self.cutout(bytes) = "CUT:#{bytes}"
      def self.white(png) = "WHITE:#{png}"
      def self.color(_a, _b) = { "delta_e" => 5.0 }
      def self.compose(parts) = "KIT[#{parts.map { |p| "#{p[:qty]}x#{p[:png]}@#{p[:scale]}" }.join('+')}]"
      def self.art(png, spec, background: nil, parts: [])
        [ "ART:#{png}:#{spec[:title]}|#{spec[:items].map { |i| i[:text] }.join('/')}|fundo=#{background || '-'}|partes=#{parts.map { |x| x[:label] }.join('+')}|pontos=#{spec[:points].inspect}",
          [ 10, 20, 30 ], spec[:title].to_s.include?("ERRO") ? [ "texto sobre o produto: \"x\"" ] : [] ]
      end
    end
  end

  # router falso: devolve uma imagem por chamada e as respostas de conferência na ordem dada
  def router(verdicts)
    Class.new do
      attr_reader :images, :prompts

      def initialize(verdicts) = (@verdicts = verdicts) && (@images = 0) && (@prompts = [])
      def image(_model, prompt, refs)
        return [ "CENARIO", "image/png", 0.039 ] if prompt.include?("Sem produtos, sem pessoas")

        @prompts << [ prompt, refs.size ]
        @images += 1
        [ "IMG#{@images}", "image/png", 0.139 ]
      end
      attr_accessor :texts

      def json(_model, prompt, _urls, **)
        return [ @texts, 0.02 ] if prompt.include?("textos das artes de uma galeria")
        return [ { "pontos" => [ [ 500, 300 ], nil ] }, 0.001 ] if prompt.include?("ponto [x, y]")

        [ { "aprovada" => @verdicts.shift != false, "motivo" => "ok", "textos_gerada" => [ "Marca X" ] }, 0.012 ]
      end
    end.new(verdicts)
  end

  before { allow(Erp::ImageOptimizer).to receive(:call) { |b, m| [ b, m ] } }

  def run(opts, verdicts: [], texts: {}, kit_source: nil)
    r = router(verdicts)
    r.texts = texts
    described_class.new(product, user: user, router: r, tools: tools, kit_source: kit_source).call(opts)
    r
  end

  it "capa pelo recorte da foto real (sem custo) e cenas pela IA com a foto real anexada, todas pendentes de aprovação" do
    r = run({ "white" => true, "scenes" => %w[uso ambiente] })

    fotos = product.assets.where(kind: "foto").order(:position)
    expect(fotos.map(&:scene)).to eq(%w[capa uso ambiente])
    expect(fotos.first).to have_attributes(origin: "recorte", review_status: "pendente", source_asset_id: ref.id)
    expect(fotos.first.data).to eq("WHITE:CUT:REAL")
    expect(fotos.second).to have_attributes(origin: "ia", review_status: "pendente")
    expect(r.prompts.first.first).to include("IDÊNTICO", "produto: Escova Rotativa", "marca: Marca X").and(include("Sem nenhum texto adicional"))
    expect(product.reload.images_job).to include("state" => "done", "total" => 3, "done" => 3)
    expect(product.images_job["cost_usd"]).to be_within(0.0001).of(2 * (0.139 + 0.012))

    gens = CatalogImageGeneration.where(catalog_product: product)
    expect(gens.where(purpose: "cena").pluck(:status, :cost_usd).map { |s, c| [ s, c.to_f ] }).to eq([ [ "gerada", 0.139 ], [ "gerada", 0.139 ] ])
    expect(gens.where(purpose: "conferencia").count).to eq(2)
    expect(gens.first).to have_attributes(company_id: company.id, user_id: user.id, key_source: "platform", model: Ai::Platform.image_model)
  end

  describe "créditos para imagens com IA (22/12/2026)" do
    before { company.update!(images_free: false) }

    it "cada imagem gerada gasta 1 crédito, inclusive a reprovada e refeita; o recorte não gasta" do
      Credits::Ledger.grant!(company, 10, source: "compra", description: "pacote")
      run({ "white" => true, "scenes" => %w[uso] }, verdicts: [ false, true ])
      expect(Credits::Ledger.balance(company)).to eq(8)
      expect(company.credit_entries.where(kind: "uso").pluck(:description)).to all(include("Imagem com IA: Escova Rotativa"))
    end

    it "sem créditos, para antes da imagem da IA e avisa; o que não é IA sai" do
      Credits::Ledger.grant!(company, 1, source: "compra", description: "pacote")
      run({ "white" => true, "scenes" => %w[uso ambiente] })
      expect(product.assets.where(kind: "foto").pluck(:scene)).to contain_exactly("uso", "capa")
      expect(product.reload.images_job["warnings"].join).to include("créditos para imagens com IA acabaram")
      expect(Credits::Ledger.balance(company)).to eq(0)
    end
  end

  it "reprovada na conferência é refeita uma vez; se reprovar de novo, fica com o aviso para o usuário decidir" do
    run({ "white" => false, "scenes" => %w[uso] }, verdicts: [ false, false ])

    foto = product.assets.find_by(scene: "uso")
    expect(foto.data).to eq("IMG2")
    expect(foto.check).to include("aprovada" => false, "tentativa" => 2)
    expect(CatalogImageGeneration.where(purpose: "cena").order(:id).pluck(:status, :attempt)).to eq([ [ "descartada", 1 ], [ "reprovada", 2 ] ])
  end

  it "aprovada na segunda tentativa fica aprovada pela conferência" do
    run({ "white" => false, "scenes" => %w[uso] }, verdicts: [ false, true ])
    expect(product.assets.find_by(scene: "uso").check).to include("aprovada" => true, "tentativa" => 2)
  end

  it "produto de cor: a cor medida diferente reprova mesmo com o conferidor aprovando" do
    product.update!(kind: "variations", variation_axes: [ "Tom" ], variations: [ { "key" => "v1", "sku" => "B-1", "attrs" => { "Tom" => "103" } } ])
    product.assets.create!(kind: "referencia", origin: "real", variation_key: "v1", mime: "image/png", data: "TOM103", position: 2)
    def tools.color(_a, _b) = { "delta_e" => 30.0 }

    r = run({ "white" => false, "scenes" => %w[ambiente], "variation_keys" => [ "v1" ] })

    foto = product.assets.find_by(scene: "ambiente", variation_key: "v1")
    expect(foto.check).to include("aprovada" => false, "delta_e" => 30.0)
    expect(r.prompts.first.first).to include("variação: Tom 103")
  end

  it "para no limite diário de fotos geradas da conta" do
    company.update!(image_daily_limit: 1)
    run({ "white" => false, "scenes" => %w[uso ambiente detalhe] })

    expect(product.assets.where(kind: "foto").count).to eq(1)
    expect(product.reload.images_job["warnings"]).to include(a_string_including("Limite diário"))
  end

  it "sem a chave da IA do Lunna, avisa e não gera nada" do
    PlatformSetting.current.update!(openrouter_api_key: nil)
    described_class.new(product, user: user, tools: tools).call({ "white" => false, "scenes" => %w[uso] })

    expect(product.reload.images_job).to include("state" => "failed", "message" => Ai::Platform::UNAVAILABLE)
    expect(CatalogImageGeneration.count).to eq(0)
  end

  it "gerar de novo troca só aquela foto, na mesma posição" do
    run({ "white" => true, "scenes" => %w[uso] })
    old = product.assets.find_by(scene: "uso")

    run({ "asset_id" => old.id })

    novo = product.assets.find_by(scene: "uso")
    expect(novo.id).not_to eq(old.id)
    expect(novo.position).to eq(old.position)
    expect(product.assets.where(kind: "foto").count).to eq(2)
  end

  describe "artes com texto" do
    before do
      product.update!(technical_sheet: [ { "name" => "Potência", "value" => "1100 W" }, { "name" => "Altura", "value" => "38 cm" },
                                         { "name" => "Voltagem", "value" => "Bivolt" } ], description: "Escova que seca e modela.")
    end

    it "textos desenhados pelo código com dados da ficha, cenário único e conferência; número fora da ficha derruba o item; arte sem dados é pulada com aviso" do
      texts = {
        "diferencial" => { "titulo" => "Seca e *modela*", "apoio" => "Escova de 1100 W", "fontes" => [ "ficha" ],
                           "itens" => [ { "texto" => "Potência de 1100 W", "icone" => "bolt" }, { "texto" => "Bivolt", "icone" => "power" }, { "texto" => "Motor de 2000 W", "icone" => "bolt" } ] },
        "beneficio" => { "titulo" => "Menos *frizz*", "itens" => [ { "texto" => "Íon", "detalhe" => "controla o frizz", "icone" => "spa" }, { "texto" => "Bivolt", "detalhe" => "leve na viagem", "icone" => "inventado" } ] },
        "duvidas" => { "titulo" => "Antes de comprar", "itens" => [ { "texto" => "Garantia", "detalhe" => "12 meses" } ] }
      }
      run({ "white" => false, "scenes" => [], "arts" => %w[diferencial beneficio medidas duvidas], "diretor" => false }, texts: texts)

      dif = product.assets.find_by(scene: "arte_diferencial")
      expect(dif).to have_attributes(origin: "arte", review_status: "pendente")
      expect(dif.data.force_encoding("UTF-8")).to start_with("ART:CUT:REAL:Seca e *modela*|Potência de 1100 W/Bivolt|fundo=CENARIO") # "2000 W" saiu
      expect(dif.check).to include("aprovada" => true)
      ben = product.assets.find_by(scene: "arte_beneficio")
      expect(ben.check.dig("arte", "itens").map { |i| i["icone"] }).to eq(%w[spa check]) # ícone fora da lista vira "check"
      expect(ben.data.force_encoding("UTF-8")).to include("pontos=[[500, 300], nil]")
      expect(product.assets.find_by(scene: "arte_medidas").check.dig("arte", "itens").first).to include("chave" => "altura", "detalhe" => "38 cm")
      expect(product.assets.find_by(scene: "arte_duvidas")).to be_nil
      expect(product.reload.images_job["warnings"]).to include(a_string_including("Tira-dúvidas: faltam dados"))
      expect(product.images_job["accent"]).to eq([ 10, 20, 30 ])
      expect(product.assets.where(kind: "fundo").count).to eq(1) # um cenário para a galeria toda
      expect(CatalogImageGeneration.where(scene: "fundo").sum(:cost_usd).to_f).to eq(0.039)
      expect(CatalogImageGeneration.find_by(purpose: "texto", scene: "artes")).to have_attributes(cost_usd: 0.02)
    end

    it "arte com problema na conferência (texto sobre o produto) fica marcada" do
      texts = { "diferencial" => { "titulo" => "ERRO *x*", "itens" => [ { "texto" => "Bivolt" }, { "texto" => "Potência de 1100 W" } ] } }
      run({ "white" => false, "scenes" => [], "arts" => %w[diferencial], "diretor" => false }, texts: texts)
      expect(product.assets.find_by(scene: "arte_diferencial").check).to include("aprovada" => false, "motivo" => a_string_including("texto sobre o produto"))
    end

    it "só medidas, sem cenário, não chamam a IA" do
      r = run({ "white" => false, "scenes" => [], "arts" => %w[medidas], "cenario" => false, "diretor" => false })
      expect(r.images).to eq(0)
      expect(CatalogImageGeneration.count).to eq(0)
    end
  end

  describe "kit" do
    let(:kit_source) do
      Class.new do
        def parts(comps) = comps.map { |c| Catalog::Images::KitSource::Part.new(sku: c["sku"], name: c["sku"], qty: c["quantity"].to_i, scale: c["sku"] == "SEC" ? 30 : 10, photo: "FOTO-#{c['sku']}", mime: "image/jpeg") }
        def missing = []
      end.new
    end

    it "capa montada com os recortes reais dos componentes (quantidade e tamanho), e a cena usa a montagem como referência" do
      product.update!(kind: "kit", kit_components: [ { "sku" => "SEC", "quantity" => 1 }, { "sku" => "DIF", "quantity" => 2 } ], use_component_photos: true)
      allow(CatalogProduct).to receive(:valid_gtin?).and_return(true)

      r = run({ "white" => true, "scenes" => %w[ambiente] }, kit_source: kit_source)

      capa = product.assets.find_by(scene: "capa")
      expect(capa.data).to eq("WHITE:KIT[1xCUT:FOTO-SEC@30+2xCUT:FOTO-DIF@10]")
      expect(capa.check["motivo"]).to include("montagem dos recortes reais")
      expect(r.prompts.first.first).to include("É um KIT")
      expect(r.prompts.first.last).to eq(3) # montagem + 2 componentes
    end

    it "kit por variação: um conjunto por variação, com os componentes daquela variação" do
      product.update!(kind: "kit", kit_with_variations: true, kit_simple_sku: "DIF", variation_axes: [ "Voltagem" ],
                      common_components: [ { "sku" => "DIF", "quantity" => 1 } ],
                      variations: [ { "key" => "v110", "sku" => "KIT-110", "kit" => true, "attrs" => { "Voltagem" => "110V" }, "components" => [ { "sku" => "SEC-110", "quantity" => 1 } ] },
                                    { "key" => "v220", "sku" => "KIT-220", "kit" => true, "attrs" => { "Voltagem" => "220V" }, "components" => [ { "sku" => "SEC-220", "quantity" => 1 } ] } ])
      run({ "white" => true, "scenes" => [] }, kit_source: kit_source)

      capas = product.assets.where(scene: "capa").index_by(&:variation_key)
      expect(capas.keys).to contain_exactly(nil, "v110", "v220")
      expect(capas["v110"].data).to include("FOTO-SEC-110", "FOTO-DIF")
      expect(capas["v220"].data).to include("FOTO-SEC-220")
    end
  end

  it "orientações para as imagens (18/12/2026) entram em cada imagem gerada pela IA, inclusive no 'Excluir e gerar nova'" do
    product.update!(images_guidance: "fundo claro, sem modelo masculino, mostrar o produto na mão")
    r = run({ "white" => true, "scenes" => %w[uso] })
    expect(r.prompts.map(&:first)).to all(include("Orientações do vendedor para todas as imagens", "sem modelo masculino"))

    foto = product.assets.find_by(scene: "uso")
    r2 = run({ "asset_id" => foto.id, "note" => "mais luz" })
    expect(r2.prompts.last.first).to include("pedido do vendedor: mais luz", "fundo claro, sem modelo masculino")
  end
end
