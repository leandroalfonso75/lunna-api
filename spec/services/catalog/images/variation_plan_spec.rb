require "rails_helper"

# Imagens próprias por variação (18/12/2026). IA simulada: nenhuma chamada paga nos testes.
RSpec.describe Catalog::Images::VariationPlan do
  let(:company) { create(:company, :with_ai, image_daily_limit: 60) }
  let(:user) { create(:user, :admin, company: company) }
  let(:variations) { %w[a b c d e].map.with_index { |k, i| { "key" => k, "sku" => "P-#{k}", "attrs" => { "Tom" => "BR0#{i + 1}" } } } }
  let(:product) { company.catalog_products.create!(kind: "variations", name: "Pó facial", variation_axes: [ "Tom" ], variations: variations) }
  let(:slots) do
    %w[capa_ia modelo amostra].map { |s| { scene: s, own: true } } +
      %w[branco_ia branco_ia_2 uso detalhe ambiente conteudo ambiente].map { |s| { scene: s, own: false } }
  end

  before do
    allow(Erp::ImageOptimizer).to receive(:call) { |b, m| [ b, m ] }
    allow(Fx::UsdBrl).to receive(:rate).and_return(5.0)
    variations.each { |v| product.assets.create!(kind: "referencia", origin: "real", mime: "image/png", data: "REF-#{v['key']}", variation_key: v["key"], position: 1) }
  end

  def save_plan(**raw) = product.update!(images_plan: described_class.normalize(raw, product))

  let(:router) do
    Class.new do
      attr_reader :prompts, :checks, :refs
      attr_accessor :verdicts

      def initialize = (@prompts = []) && (@checks = []) && (@refs = []) && (@verdicts = [])

      def image(_model, prompt, refs)
        @prompts << prompt
        @refs << Base64.decode64(refs.first.split(",").last)
        [ "IMG#{@prompts.size}", "image/png", 0.10 ]
      end

      def json(_model, prompt, _urls, **)
        @checks << prompt
        [ { "aprovada" => true, "motivo" => "ok" }.merge(@verdicts.shift || {}), 0.01 ]
      end
    end.new
  end
  let(:tools) { Module.new { def self.color(_a, _b) = { "delta_e" => 3.0 } } }

  def run(opts = {})
    Catalog::Images::Generator.new(CatalogProduct.find(product.id), user: user, router: router, tools: tools).call({ "plan" => true }.merge(opts))
    product.reload
  end

  def fotos = product.assets.where(kind: "foto").reorder(nil)

  it "3 próprias em 5 variações + 7 em comum = 22 imagens, com a foto real de cada uma" do
    save_plan(slots: slots)
    plan = described_class.new(product)
    expect([ plan.own.size, plan.common.size, plan.total, plan.pending_count ]).to eq([ 3, 7, 22, 22 ])

    run
    expect(router.prompts.size).to eq(22)
    expect(fotos.where(variation_key: nil).count).to eq(7)
    expect(fotos.where.not(variation_key: nil).group(:variation_key).count.values).to eq([ 3 ] * 5)
    expect(fotos.where(variation_key: nil).pluck(:scene)).to include("ambiente", "ambiente~2")
    expect(fotos.where(variation_key: "c").order(:position).pluck(:scene)).to eq(%w[capa_ia modelo amostra])
    expect(router.refs.last(3)).to eq([ "REF-e" ] * 3)
    expect(product.images_job).to include("state" => "done", "total" => 22, "done" => 22)
    expect(described_class.new(product).pending_count).to eq(0)
  end

  it "a orientação da variação vai para a IA, define a pessoa e é cobrada na conferência" do
    save_plan(slots: [ { scene: "modelo", own: true }, { scene: "detalhe", own: false } ], targets: [ "a" ], notes: { a: "pele muito clara, subtom rosado", z: "some" })
    expect(product.images_plan["notes"].keys).to eq([ "a" ])
    router.verdicts = [ {}, { "pedido_atendido" => false }, {} ]
    run
    common, first, retry_ = router.prompts
    expect(common).to include("TODAS as variações")
    expect(common).not_to include("pele muito clara")
    expect(first).to include("siga à risca", "pele muito clara, subtom rosado", "Tom BR01")
    expect(first).not_to match(/pele negra|pele morena/)
    expect(retry_).to include("pele muito clara", "REPROVADA por", "não seguiu a orientação") # refeita, dizendo o que errou
    expect(first).to include("Fitzpatrick I)")
    expect(router.checks[1]).to include("pedido_atendido", "pele muito clara")
    expect(router.checks[0]).not_to include("pedido_atendido")
  end

  it "imagens iguais em todas: um conjunto só, pelas fotos da primeira variação quando não há foto geral" do
    Catalog::Images::Generator.new(product, user: user, router: router, tools: tools).call("scenes" => %w[uso ambiente], "variation_keys" => [ nil ], "single" => true)
    expect(fotos.pluck(:variation_key, :scene)).to match_array([ [ nil, "uso" ], [ nil, "ambiente" ] ])
    expect(router.refs.uniq).to eq([ "REF-a" ])
    expect(router.prompts).to all(include("TODAS as variações"))
  end

  it "amostra gera só as próprias de uma variação; depois gera o que falta sem repetir; excluída volta a faltar" do
    save_plan(slots: slots, targets: %w[a b])
    run("sample_key" => "a")
    expect(fotos.pluck(:variation_key).uniq).to eq([ "a" ])
    expect(router.prompts.size).to eq(3)
    expect(described_class.new(product).pending_count).to eq(10)
    fotos.find_by(scene: "modelo").update!(review_status: "reprovada")
    expect(described_class.new(product).pending_count).to eq(11)
    run
    expect(router.prompts.size).to eq(14)
    expect(fotos.count).to eq(13)
  end

  it "para no limite diário e depois continua de onde parou" do
    company.update!(image_daily_limit: 5)
    save_plan(slots: slots, targets: %w[a b])
    run
    expect(fotos.count).to eq(5)
    expect(product.images_job["warnings"].join).to include("Limite diário", "Faltaram 8 imagens")
    company.update!(image_daily_limit: 60)
    run
    expect(fotos.count).to eq(13)
  end

  it "variação sem foto real fica de fora do total; arte com texto é sempre em comum" do
    product.assets.where(variation_key: "b").destroy_all
    save_plan(slots: [ { scene: "arte", own: true }, { scene: "capa_ia", own: true }, { scene: "nao_existe", own: true } ])
    plan = described_class.new(product)
    expect(plan.slots).to eq([ { "scene" => "capa_ia", "own" => true }, { "scene" => "arte", "own" => false } ])
    expect([ plan.without_photo, plan.total, plan.arts_pending ]).to eq([ [ "b" ], 5, 1 ])
  end

  it "artes com texto: projetadas uma vez, em comum, na quantidade que falta; se o diretor falha, o resto sai" do
    save_plan(slots: [ { scene: "modelo", own: true }, { scene: "detalhe", own: false }, { scene: "arte", own: false }, { scene: "arte", own: false } ], targets: [ "a" ])
    gen = Catalog::Images::Generator.new(CatalogProduct.find(product.id), user: user, router: router, tools: tools)
    allow(gen).to receive(:v3_plan).and_return([ { "template" => "hero" }, { "template" => "person" }, { "template" => "steps" } ])
    tasks = gen.send(:plan_tasks)
    expect(tasks.map { |t| [ t[:key], t[:scene], t[:position] ] }).to eq([ [ nil, "detalhe", 1 ], [ nil, "arte_hero_0", 2 ], [ nil, "arte_steps_1", 3 ], [ "a", "modelo", 1 ] ])

    allow(gen).to receive(:v3_plan).and_raise(Catalog::Images::Config::Error, "sem projeto")
    gen.call("plan" => true)
    expect(fotos.pluck(:scene)).to match_array(%w[detalhe modelo])
    expect(product.reload.images_job["warnings"].join).to include("sem projeto")
  end

  it "estima pelo custo real do modelo quando há histórico; sem histórico, pelos valores medidos" do
    config = Catalog::Images::Config.new(company)
    est = Catalog::Images::Estimate.new(config).call(22)
    expect(est).to include(images: 22, usd_brl: 5.0, remaining_today: 60)
    expect(est[:cost_usd]).to be_within(0.01).of(22 * (0.1352 + 0.0099) * 1.6)
    expect(est[:cost_brl]).to be_within(0.05).of(est[:cost_usd] * 5)

    base = { company: company, catalog_product: product, key_source: "platform", status: "gerada" }
    10.times { CatalogImageGeneration.create!(**base, purpose: "cena", model: config.image_model, attempt: 1, cost_usd: 0.20) }
    5.times { CatalogImageGeneration.create!(**base, purpose: "cena", model: config.image_model, attempt: 2, cost_usd: 0.20) }
    CatalogImageGeneration.create!(**base, purpose: "conferencia", model: "x", cost_usd: 0.02)
    est = Catalog::Images::Estimate.new(config).call(10)
    expect(est).to include(cost_usd: 3.3, cost_max_usd: 4.4)
    expect(Catalog::Images::Estimate.new(config).call(0)).to include(images: 0, cost_usd: 0)
  end

  it "sugere a orientação de cada variação pela foto e pelo nome, e registra o custo" do
    t = Module.new { def self.thumb(_b, _s) = "T" }
    r = double(json: [ { "variacoes" => [ { "n" => 1, "texto" => "pele clara, subtom rosado" }, { "n" => 2, "texto" => "" }, { "n" => 9, "texto" => "x" } ] }, 0.004 ])
    got = Catalog::Images::VariationNotes.new(product, user: user, router: r, tools: t).call(%w[a b])
    expect(got).to eq("a" => "pele clara, subtom rosado")
    expect(CatalogImageGeneration.last).to have_attributes(purpose: "texto", scene: "orientacoes")
    expect(r).to have_received(:json).with(anything, include("Tom BR01", "imagem 2"), [ String, String ], reasoning: false)
  end
end
