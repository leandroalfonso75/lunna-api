require "rails_helper"

# Artes v3 (29/11/2026): diretor de arte (IA) projeta, o Lunna desenha e confere; IA e desenho simulados.
RSpec.describe Catalog::Images::ArtDirector do
  let(:company) { create(:company, :with_ai, image_key_source: "company") }
  let(:user) { create(:user, :admin, company: company) }
  let(:product) do
    p = company.catalog_products.new(kind: "variations", name: "Base Glow", brand: "Marca X", description: "Base de 30 ml com FPS 15. Resistente à água.",
                                     variation_axes: [ "Tom" ], variations: [ { "key" => "a", "sku" => "B-1", "attrs" => { "Tom" => "101" } }, { "key" => "b", "sku" => "B-2", "attrs" => { "Tom" => "103" } } ])
    p.save!(validate: false)
    p
  end

  let(:director) do
    described_class.new(product, router: nil, model: "m", corpus: Catalog::Images::ArtText.new(product).corpus,
                                 variations: [ { key: "a", label: "101" }, { key: "b", label: "103" } ])
  end

  it "confere o projeto com os dados: número inventado derruba o texto; molde sem o dado que precisa é descartado" do
    page = director.sanitize("template" => "numbers", "title" => "Base de 30 ml", "accent" => "30",
                             "numbers" => [ { "value" => "30 ml", "label" => "frasco" }, { "value" => "FPS 15", "label" => "proteção" }, { "value" => "24 h", "label" => "duração" } ])
    expect(page["numbers"].map { |n| n["value"] }).to eq([ "30 ml", "FPS 15" ]) # "24 h" não está nos dados

    expect(director.sanitize("template" => "numbers", "title" => "x", "numbers" => [ { "value" => "24 h" } ])).to be_nil
    expect(director.sanitize("template" => "measures", "title" => "Tamanho")).to be_nil # sem medida
    expect(director.sanitize("template" => "pessoa", "title" => "x")).to be_nil # molde que não existe
    cmp = director.sanitize("template" => "compare", "title" => "Escolha o tom",
                            "compare" => [ { "variation_key" => "a", "items" => [ "Pele clara" ] }, { "variation_key" => "zzz" }, { "variation_key" => "b" } ])
    expect(cmp["compare"].map { |c| c["variation_key"] }).to eq(%w[a b])
  end

  it "texto longo demais sai inteiro (nunca frase cortada no meio)" do
    page = director.sanitize("template" => "cards", "title" => "Cuidado",
                             "items" => [ { "title" => "Resistente à água", "text" => "a" * 200 }, { "title" => "FPS 15", "text" => "Proteção diária" } ])
    expect(page["items"].first["text"]).to eq("")
    expect(page["items"].last["text"]).to eq("Proteção diária")
  end
end

RSpec.describe Catalog::Images::Generator, "artes v3" do
  let(:company) { create(:company, :with_ai, image_key_source: "company") }
  let(:user) { create(:user, :admin, company: company) }
  let(:product) do
    p = company.catalog_products.new(kind: "variations", name: "Base Glow", brand: "Marca X", description: "Base de 30 ml com FPS 15.",
                                     variation_axes: [ "Tom" ], variations: [ { "key" => "a", "sku" => "B-1", "attrs" => { "Tom" => "101" } }, { "key" => "b", "sku" => "B-2", "attrs" => { "Tom" => "103" } } ])
    p.save!(validate: false)
    p.assets.create!(kind: "referencia", mime: "image/png", data: "P", position: 1)
    p.assets.create!(kind: "referencia", mime: "image/png", data: "A", variation_key: "a", position: 2)
    p.assets.create!(kind: "referencia", mime: "image/png", data: "B", variation_key: "b", position: 3)
    p
  end

  let(:tools) do
    Module.new do
      class << self
        attr_accessor :specs
      end
      self.specs = []
      def self.cutout(b) = "CUT:#{b}"
      def self.white(p) = "W:#{p}"
      def self.thumb(b, _ = 768) = "T:#{b}"
      def self.straighten(b) = b
      def self.palette(_) = { "accent" => [ 1, 2, 3 ], "bg1" => [ 9, 9, 9 ], "bg2" => [ 8, 8, 8 ], "ink" => [ 0, 0, 0 ], "ink2" => [ 5, 5, 5 ] }
      def self.art3(png, spec)
        specs << [ png, spec ]
        [ "ART3:#{png}:#{spec['template']}:#{spec['title']}", nil, spec["title"].to_s.include?("apertado") ? [ "texto não coube: x" ] : [] ]
      end
    end
  end

  let(:router) do
    Class.new do
      attr_reader :calls

      def initialize = @calls = []
      def json(_model, prompt, _urls, **)
        @calls << prompt[0, 40]
        if prompt.include?("diretor de arte de anúncios")
          [ { "pages" => [
            { "template" => "hero", "overline" => "Base", "title" => "Pele *glow*", "accent" => "glow", "tags" => [ "FPS 15", "30 ml" ] },
            { "template" => "callouts", "title" => "Detalhes apertado", "callouts" => [ { "part" => "tampa", "title" => "Tampa", "text" => "Dourada" }, { "part" => "frasco", "title" => "Frasco", "text" => "30 ml" } ] },
            { "template" => "compare", "title" => "Escolha o tom", "compare" => [ { "variation_key" => "a", "items" => [ "Clara" ] }, { "variation_key" => "b", "items" => [ "Média" ] } ] },
            { "template" => "numbers", "title" => "Em números", "numbers" => [ { "value" => "24 h", "label" => "inventado" } ] }
          ] }, 0.03 ]
        elsif prompt.include?("devolva a caixa")
          [ { "caixas" => { "tampa" => [ 400, 0, 600, 200 ], "frasco" => [ 300, 300, 700, 1000 ] } }, 0.002 ]
        elsif prompt.include?("revisa, como diretor")
          if prompt.include?("Detalhes apertado")
            [ { "ok" => false, "motivos" => [ "título apertado" ], "page" => { "template" => "callouts", "title" => "Detalhes",
                                                                            "callouts" => [ { "part" => "tampa", "title" => "Tampa", "text" => "Dourada" }, { "part" => "frasco", "title" => "Frasco", "text" => "30 ml" } ] } }, 0.01 ]
          else
            [ { "ok" => true }, 0.01 ]
          end
        else
          [ {}, 0 ]
        end
      end
    end.new
  end

  before { allow(Erp::ImageOptimizer).to receive(:call) { |b, m| [ b, m ] } }

  it "projeta uma vez, desenha para o produto e cada variação, revisa (corrige o que a revisão pediu) e registra cada chamada" do
    described_class.new(product, user: user, router: router, tools: tools).call({ "white" => false, "scenes" => [], "arts" => %w[diferencial], "artes_ia" => false, "variation_keys" => [ nil, "a" ] })

    expect(product.reload.images_job).to include("state" => "done")
    expect(product.images_job["warnings"]).to include(a_string_including("(numbers) foi descartada")) # "24 h" inventado
    artes = product.assets.where(kind: "foto", origin: "arte").order(:variation_key, :position)
    expect(artes.where(variation_key: nil).pluck(:scene)).to eq(%w[arte_hero_0 arte_callouts_1 arte_compare_2])
    expect(artes.where(variation_key: "a").pluck(:scene)).to eq(%w[arte_hero_0 arte_callouts_1]) # comparação só no produto

    callout = artes.find_by(variation_key: nil, scene: "arte_callouts_1")
    expect(callout.check["revisoes"]).to eq([ [ "título apertado" ] ])
    expect(callout.check.dig("arte", "title")).to eq("Detalhes")
    expect(callout.check).to include("aprovada" => true)
    expect(callout.check.dig("arte", "itens")).to eq([ { "texto" => "Tampa", "detalhe" => "Dourada" }, { "texto" => "Frasco", "detalhe" => "30 ml" } ])
    # a variação usa a página já revisada, com o selo e o recorte dela
    var_spec = tools.specs.find { |png, sp| png == "CUT:A" && sp["template"] == "callouts" }.last
    expect(var_spec).to include("title" => "Detalhes", "badge" => "Tom 101")
    expect(var_spec["callouts"].first["point"]).to eq([ 500, 100 ]) # centro da caixa da tampa
    cmp_spec = tools.specs.find { |_, sp| sp["template"] == "compare" }.last
    expect(cmp_spec["compare"].map { |c| [ c["name"], c["png_bytes"] ] }).to eq([ [ "Tom 101", "CUT:A" ], [ "Tom 103", "CUT:B" ] ])

    gens = CatalogImageGeneration.where(catalog_product: product)
    expect(gens.where(scene: "diretor").count).to eq(1)
    expect(gens.where(scene: "localizar").count).to eq(1)
    expect(gens.where(scene: "revisao").count).to be >= 3
    expect(product.images_job["cost_usd"]).to be > 0.03
  end

  it "editar o texto de uma arte v3 redesenha sem IA, com o mesmo molde" do
    described_class.new(product, user: user, router: router, tools: tools).call({ "white" => false, "scenes" => [], "arts" => %w[diferencial], "artes_ia" => false, "variation_keys" => [ nil ] })
    hero = product.assets.find_by(scene: "arte_hero_0")
    stub_const("Catalog::Images::Tools", tools)

    Catalog::Images::ArtRender.edit!(hero, title: "Pele radiante", support: "Base de 30 ml", items: [ { text: "FPS 15", detail: "" } ])

    expect(hero.reload.check.dig("arte", "tags")).to eq([ "FPS 15" ])
    expect(hero.check.dig("arte", "title")).to eq("Pele radiante")
    expect(tools.specs.last.last).to include("template" => "hero", "title" => "Pele radiante", "subtitle" => "Base de 30 ml")
  end
end

RSpec.describe Catalog::Images::ArtDirector, "artes com pessoa" do
  let(:company) { create(:company) }
  let(:product) { company.catalog_products.create!(kind: "simple", name: "Base Glow", description: "Base de 30 ml que ilumina a pele.") }

  def director(people:)
    described_class.new(product, router: nil, model: "m", corpus: Catalog::Images::ArtText.new(product).corpus, variations: [], people: people)
  end

  it "molde de pessoa só com a opção ligada; antes e depois exige os 2 rótulos" do
    pg = { "template" => "person", "title" => "Pele iluminada", "person" => { "kind" => "uso", "scene" => "Mulher aplicando a base", "shows_product" => true } }
    expect(director(people: false).sanitize(pg)).to be_nil
    expect(director(people: true).sanitize(pg)["person"]).to include("kind" => "uso", "shows_product" => true)

    ad = { "template" => "person", "title" => "Antes e depois", "person" => { "kind" => "antes_depois", "scene" => "Rosto dividido", "labels" => [ "Sem base" ] } }
    expect(director(people: true).sanitize(ad)).to be_nil
    expect(director(people: true).sanitize(ad.deep_merge("person" => { "labels" => [ "Sem base", "Com base" ] }))["person"]).to include("shows_product" => false)
  end
end

RSpec.describe Catalog::Images::Generator, "arte com pessoa" do
  let(:company) { create(:company, :with_ai, image_key_source: "company", image_daily_limit: 10) }
  let(:user) { create(:user, :admin, company: company) }
  let(:product) do
    p = company.catalog_products.create!(kind: "simple", name: "Escova", description: "Escova de 1100 W.")
    p.assets.create!(kind: "referencia", mime: "image/png", data: "REAL", position: 1)
    p
  end
  let(:tools) do
    Module.new do
      class << self
        attr_accessor :specs
      end
      self.specs = []
      def self.cutout(b) = "CUT:#{b}"
      def self.white(p) = "W:#{p}"
      def self.thumb(b, _ = 768) = "T"
      def self.straighten(b) = b
      def self.color(_a, _b) = { "delta_e" => 1.0 }
      def self.palette(_) = { "accent" => [ 1, 2, 3 ], "bg1" => [ 9, 9, 9 ], "bg2" => [ 8, 8, 8 ], "ink" => [ 0, 0, 0 ], "ink2" => [ 5, 5, 5 ] }
      def self.art3(png, spec)
        specs << spec
        [ "ART3:#{spec['template']}", nil, [] ]
      end
    end
  end
  let(:router) do
    Class.new do
      attr_reader :image_prompts

      def initialize = @image_prompts = []
      def image(_m, prompt, refs)
        @image_prompts << [ prompt, refs.size ]
        [ "FOTO#{@image_prompts.size}", "image/jpeg", 0.14 ]
      end
      def json(_m, prompt, _u, **)
        if prompt.include?("diretor de arte de anúncios")
          [ { "pages" => [ { "template" => "hero", "title" => "Escova *top*", "accent" => "top" },
                           { "template" => "person", "title" => "Cabelo pronto", "person" => { "kind" => "uso", "scene" => "Mulher escovando o cabelo", "shows_product" => true } },
                           { "template" => "person", "title" => "De novo", "person" => { "kind" => "uso", "scene" => "Outra cena", "shows_product" => false } },
                           { "template" => "person", "title" => "Terceira", "person" => { "kind" => "uso", "scene" => "Mais uma", "shows_product" => false } } ] }, 0.03 ]
        elsif prompt.include?("Imagem 1 = foto REAL") # conferência de fidelidade: reprova o produto desenhado pela IA
          [ { "aprovada" => false, "motivo" => "logotipo diferente" }, 0.01 ]
        elsif prompt.include?("revisa, como diretor")
          [ { "ok" => true }, 0.01 ]
        else
          [ {}, 0 ]
        end
      end
    end.new
  end

  before { allow(Erp::ImageOptimizer).to receive(:call) { |b, m| [ b, m ] } }

  it "no máximo 2 com pessoa; produto reprovado na conferência vira cena sem ele + produto real; marca de imagem ilustrativa; conta no limite" do
    described_class.new(product, user: user, router: router, tools: tools).call({ "white" => false, "scenes" => [], "arts" => %w[diferencial], "artes_ia" => false, "pessoas" => true })

    expect(product.assets.where(kind: "foto", origin: "arte").pluck(:scene)).to eq(%w[arte_hero_0 arte_person_1 arte_person_2]) # a 3ª pessoa saiu
    expect(router.image_prompts.map(&:last)).to eq([ 1, 0, 0 ]) # com a foto real; reprovada -> sem produto; a outra já sem
    expect(router.image_prompts[1].first).to include("produto NÃO aparece")
    person_specs = tools.specs.select { |s| s["template"] == "person" }
    expect(person_specs.map { |s| s["ilustrativa"] }.uniq).to eq([ "Imagem ilustrativa" ])
    expect(person_specs.first).to include("photo_bytes" => "FOTO2", "inset" => true)
    gens = CatalogImageGeneration.where(catalog_product: product, scene: "arte_pessoa", purpose: "cena")
    expect(gens.pluck(:status)).to eq(%w[descartada gerada gerada])
    expect(Catalog::Images::Config.new(company).used_today).to eq(3)
  end

  it "sem a opção, o diretor não recebe o molde de pessoa e nada com pessoa é gerado" do
    described_class.new(product, user: user, router: router, tools: tools).call({ "white" => false, "scenes" => [], "arts" => %w[diferencial], "artes_ia" => false })
    expect(product.assets.where(kind: "foto", origin: "arte").pluck(:scene)).to eq(%w[arte_hero_0])
    expect(router.image_prompts).to be_empty
  end
end
