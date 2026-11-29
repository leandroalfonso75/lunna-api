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
    end
  end

  # router falso: devolve uma imagem por chamada e as respostas de conferência na ordem dada
  def router(verdicts)
    Class.new do
      attr_reader :images, :prompts

      def initialize(verdicts) = (@verdicts = verdicts) && (@images = 0) && (@prompts = [])
      def image(_model, prompt, refs)
        @prompts << [ prompt, refs.size ]
        @images += 1
        [ "IMG#{@images}", "image/png", 0.139 ]
      end
      def json(_model, _prompt, _urls) = [ { "aprovada" => @verdicts.shift != false, "motivo" => "ok", "textos_gerada" => [ "Marca X" ] }, 0.012 ]
    end.new(verdicts)
  end

  before { allow(Erp::ImageOptimizer).to receive(:call) { |b, m| [ b, m ] } }

  def run(opts, verdicts: [])
    r = router(verdicts)
    described_class.new(product, user: user, router: r, tools: tools).call(opts)
    r
  end

  it "capa pelo recorte da foto real (sem custo) e cenas pela IA com a foto real anexada, todas pendentes de aprovação" do
    r = run({ "scenes" => %w[uso ambiente] })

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
    expect(gens.first).to have_attributes(company_id: company.id, user_id: user.id, key_source: "company", model: Catalog::Images::Config::DEFAULT_IMAGE_MODEL)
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
    expect(product.reload.images_job["message"]).to include("Limite diário")
  end

  it "chave da plataforma por padrão: sem ela configurada, avisa e não gera nada" do
    company.update!(image_key_source: "platform")
    described_class.new(product, user: user, tools: tools).call({ "white" => false, "scenes" => %w[uso] })

    expect(product.reload.images_job).to include("state" => "failed", "message" => a_string_including("chave da plataforma"))
    expect(CatalogImageGeneration.count).to eq(0)
  end

  it "gerar de novo troca só aquela foto, na mesma posição" do
    run({ "scenes" => %w[uso] })
    old = product.assets.find_by(scene: "uso")

    run({ "asset_id" => old.id })

    novo = product.assets.find_by(scene: "uso")
    expect(novo.id).not_to eq(old.id)
    expect(novo.position).to eq(old.position)
    expect(product.assets.where(kind: "foto").count).to eq(2)
  end
end
