require "rails_helper"

RSpec.describe "/api/promotions", type: :request do
  include ActiveJob::TestHelper

  let(:company) { create(:company, tax_pct: 10, fixed_expenses_pct: 5, min_margin_pct: 9) }
  let(:member) { create(:user, company: company) }
  let(:admin) { create(:user, :admin, company: company) }
  let(:account) { create(:ml_account, company: company) }
  let!(:item) { create(:ml_item, ml_account: account, sku: "SKU-A", price: 100, ship_cost: 10, fee_now: 10, fee_details: { "percentage_fee" => 10, "fixed_fee" => 0 }) }
  let!(:sibling) { create(:ml_item, ml_account: account, sku: "SKU-A", price: 100) }
  let(:fees) { { "price" => 95, "sale_fee" => 9.5, "percentage_fee" => 10, "fixed_fee" => 0 } }

  before do
    create(:olist_product, company: company, sku: "SKU-A", cost_price: 40, status: "A", kind: "S")
    MlPromotion.create!(ml_account: account, promotion_id: "C-1", promotion_type: "SELLER_CAMPAIGN", name: "Campanha 20%", status: "started")
    MlPromotionOffer.create!(ml_account: account, item_id: item.item_id, promotion_id: "C-1", promotion_type: "SELLER_CAMPAIGN",
      name: "Campanha 20%", status: "started", price: 90, original_price: 100, min_price: 50, max_price: 95, fees: fees)
    MlPromotionOffer.create!(ml_account: account, item_id: item.item_id, promotion_id: "P-2", promotion_type: "DEAL",
      name: "Evento", status: "candidate", original_price: 100, min_price: 50, max_price: 90, meli_percentage: 2, fees: fees,
      finish_date: 5.days.from_now) # o ML banca 2% do preço original: no mesmo preço, rende mais
  end

  it "mostra a promoção atual e a melhor oferta; dentro dos limites, não troca por oferta que reduz o lucro" do
    get "/api/promotions", params: { account_id: account.id }, headers: auth_headers(member)

    row = json["items"].find { |r| r["item_id"] == item.item_id }
    # hoje: 90 (lucro 17,50, margem 19,44%), dentro da mínima de 9%: buscar a mínima reduziria o lucro
    expect(row["current"]).to include("name" => "Campanha 20%", "price" => 90.0)
    expect(row["best"]).to include("name" => "Campanha 20%", "price" => 90.0, "action" => "manter")
    expect(row["status"]["key"]).to eq("ok")
    expect(json["promotions"].first).to include("promotion_id" => "C-1", "active_items" => 1)
  end

  it "com permissão para reduzir a margem, desce o preço até a tolerância" do
    company.update!(promo_allow_margin_drop: true, promo_margin_drop_tolerance: 5)

    get "/api/promotions", params: { account_id: account.id }, headers: auth_headers(member)

    row = json["items"].find { |r| r["item_id"] == item.item_id }
    expect(row["best"]).to include("name" => "Campanha 20%", "action" => "editar_preco")
    expect(row["best"]["margin_pct"]).to be_within(0.02).of(14.44)
    # o lucro por unidade cai: não é "Trocar por melhor" (27/11/2026), é "Baixar preço até o alvo", fora do ganho do card
    expect(row["status"]).to include("key" => "baixar_alvo", "label" => "Baixar preço até o alvo")
    expect(row["gain"]).to be < 0
    expect(json["summary"]).to include("to_switch" => 0, "switch_gain" => 0.0, "to_lower" => 1)
    expect(json["summary"]["lower_loss"]).to eq(row["gain"])
    expect(json["counts"]["baixar_alvo"]).to eq(1)
    expect(row["drop_ref"]).to include("tolerance_pp" => 5.0, "used_pp" => 0.0, "source" => nil)
    expect(row["drop_ref"]["ref_pct"]).to be_within(0.02).of(19.44)
  end

  it "margem máxima por anúncio, aplicada aos outros anúncios do mesmo SKU (só administrador)" do
    patch "/api/promotions/items/#{item.item_id}/settings", params: { account_id: account.id, max_margin_pct: 15 }, headers: auth_headers(member)
    expect(response).to have_http_status(:forbidden)

    patch "/api/promotions/items/#{item.item_id}/settings",
      params: { account_id: account.id, min_margin_pct: 10, max_margin_pct: 15, apply_to_sku: true }, headers: auth_headers(admin)

    expect(response).to have_http_status(:ok)
    expect(json["settings"]).to include("min_margin_pct" => 10.0, "max_margin_pct" => 15.0, "apply_to_sku" => true)
    expect(json["best"]["margin_pct"]).to be_within(0.01).of(10.0) # acima da máxima: vai para perto da mínima
    expect(MlPromotionSetting.find_by(item_id: sibling.item_id)).to have_attributes(max_margin_pct: 15, apply_to_sku: true)
  end

  it "margem máxima menor que a mínima é recusada" do
    patch "/api/promotions/items/#{item.item_id}/settings", params: { account_id: account.id, min_margin_pct: 20, max_margin_pct: 10 }, headers: auth_headers(admin)

    expect(response).to have_http_status(:unprocessable_entity)
  end

  it "exporta todas as ofertas em CSV" do
    get "/api/promotions/export", params: { account_id: account.id }, headers: auth_headers(member)

    expect(response.media_type).to eq("text/csv")
    lines = response.body.lines
    expect(lines.size).to eq(3)
    expect(lines.last).to include("Evento")
  end

  it "aplicar e aplicar em lote são só para administrador; o lote vai para a fila" do
    post "/api/promotions/items/#{item.item_id}/apply", params: { account_id: account.id }, headers: auth_headers(member)
    expect(response).to have_http_status(:forbidden)

    expect {
      post "/api/promotions/apply_best", params: { account_id: account.id, item_ids: [ item.item_id, "MLB-OUTRA-CONTA" ] }, headers: auth_headers(admin)
    }.to have_enqueued_job(Ml::PromotionsApplyJob).with(account.id, [ item.item_id ], admin.id)
    expect(json["queued"]).to eq(1)
  end

  it "margem máxima geral da empresa vale para anúncio sem margem própria" do
    company.update!(max_margin_pct: 15)

    get "/api/promotions", params: { account_id: account.id }, headers: auth_headers(member)

    row = json["items"].find { |r| r["item_id"] == item.item_id }
    expect(row["settings"]["effective_max_pct"]).to eq(15.0)
    expect(row["status"]["key"]).to eq("acima_maxima")
    expect(row["best"]["margin_pct"]).to be_within(0.01).of(9.0)
  end

  it "limites por valor apagam a margem do anúncio, e valem também para as outras variações do produto" do
    parent = create(:olist_product, company: company, sku: "PAI", status: "A", kind: "V", variation_kind: "P")
    OlistProduct.where(company_id: company.id, sku: "SKU-A").update_all(parent_olist_id: parent.olist_id, variation_kind: "V")
    create(:olist_product, company: company, sku: "SKU-B", status: "A", kind: "S", variation_kind: "V", parent_olist_id: parent.olist_id)
    other_variation = create(:ml_item, ml_account: account, sku: "SKU-B")

    patch "/api/promotions/items/#{item.item_id}/settings",
      params: { account_id: account.id, limit_mode: "price", min_price: 60, max_price: 90, min_margin_pct: 30, apply_to_variations: true },
      headers: auth_headers(admin)

    expect(response).to have_http_status(:ok)
    expect(json["settings"]).to include("limit_mode" => "price", "min_price" => 60.0, "max_price" => 90.0, "min_margin_pct" => nil)
    expect(json["best"]["price"]).to eq(90.0)
    expect(json["variation_items"].map { |v| v["item_id"] }).to eq([ other_variation.item_id ])
    expect(MlPromotionSetting.find_by(item_id: other_variation.item_id)).to have_attributes(limit_mode: "price", max_price: 90)
  end

  it "margem pós Ads: custo de Ads por unidade dos últimos 15 dias" do
    MlAdItemDaily.create!(ml_account: account, item_id: item.item_id, date: 3.days.ago.to_date, cost: 30)
    order = MlOrder.create!(order_id: 77, ml_account: account, status: "paid", date_created: 3.days.ago, total_amount: 100)
    MlOrderItem.create!(order_id: order.order_id, item_id: item.item_id, quantity: 3, unit_price: 100, sale_fee: 10)

    get "/api/promotions/items/#{item.item_id}", params: { account_id: account.id }, headers: auth_headers(member)

    expect(json["ads"]).to include("spend" => 30.0, "units" => 3, "unit" => 10.0, "days" => 15)
    expect(json["current"]["costs"]["ads"]).to eq(10.0)
  end

  it "aplicar pode levar a mesma promoção aos outros anúncios do SKU, em fila" do
    allow(Painel::PromotionActions).to receive(:apply).and_return(Painel::PromotionActions::Result.new(ok: true, message: "Anúncio entrou em P-2."))

    expect {
      post "/api/promotions/items/#{item.item_id}/apply",
        params: { account_id: account.id, promotion_id: "P-2", promotion_type: "DEAL", also_sku: true }, headers: auth_headers(admin)
    }.to have_enqueued_job(Ml::PromotionsApplyJob).with(account.id, [ sibling.item_id ], admin.id, { "promotion_id" => "P-2", "promotion_type" => "DEAL" })
    expect(json).to include("queued" => 1)
    expect(json["message"]).to include("mais 1 anúncios")
  end

  it "aplicar repassa a ação da oferta do corpo (editar_preco), não o nome da ação do Rails" do
    allow(Painel::PromotionActions).to receive(:apply).and_return(Painel::PromotionActions::Result.new(ok: false, message: "x"))

    post "/api/promotions/items/#{item.item_id}/apply?account_id=#{account.id}",
      params: { promotion_id: "", promotion_type: "PRICE_DISCOUNT", action: "editar_preco", price: 65.47, force: true }.to_json,
      headers: auth_headers(admin).merge("CONTENT_TYPE" => "application/json")

    expect(Painel::PromotionActions).to have_received(:apply)
      .with(account, item.item_id, user: admin, target: hash_including(action: "editar_preco", promotion_type: "PRICE_DISCOUNT", price: 65.47, force: true))
  end

  it "a melhor oferta nunca fica acima do preço cheio do anúncio" do
    get "/api/promotions/items/#{item.item_id}", params: { account_id: account.id }, headers: auth_headers(member)

    expect(json["best"]["price"]).to be <= 100.0
  end

  it "Para revisar mostra a rodada em que o anúncio entrou e ordena da mais recente para a mais antiga (ou ao contrário)" do
    company.update!(min_margin_pct: 24) # o preço cheio dá 25%: a mínima é alcançável, mas nenhuma oferta chega nela
    run = ->(at) { account.ml_promotion_runs.create!(mode: "apply", trigger: "agendada", started_at: at, finished_at: at + 2.minutes, status: "done") }
    revisar = ->(r, id) { account.ml_promotion_actions.create!(run: r, item_id: id, kind: "revisar", source: "rotina", ok: true) }
    r1 = run.(3.days.ago)
    r2 = run.(2.days.ago)
    r3 = run.(1.day.ago)
    round = lambda do |params = {}|
      get "/api/promotions", params: { account_id: account.id, status: "para_revisar" }.merge(params), headers: auth_headers(member)
      json["items"].flat_map { |r| r["children"] || [ r ] }.find { |r| r["item_id"] == item.item_id }["review_round"]
    end

    revisar.(r1, item.item_id); revisar.(r2, item.item_id); revisar.(r3, item.item_id)
    expect(round.()).to include("run_id" => r1.id, "after_last" => false) # em revisar desde r1, sem interrupção
    expect(json).to include("sort" => "review_round", "dir" => "desc")
    expect(round.(sort: "review_round", dir: "asc")).to be_present
    expect(json).to include("dir" => "asc")

    account.ml_promotion_actions.where(run: r2).delete_all
    expect(round.()).to include("run_id" => r3.id) # saiu em r2: entrou de novo em r3

    account.ml_promotion_actions.where(run: r3).delete_all
    expect(round.()).to include("after_last" => true, "label" => a_string_including("Depois da rodada")) # entrou depois da última rodada
  end

  it "anúncio em que nenhuma oferta cabe nas regras vai para revisar, com a regra que barrou" do
    company.update!(min_margin_pct: 24) # o preço cheio dá 25%: a mínima é alcançável, mas nenhuma oferta chega nela

    get "/api/promotions", params: { account_id: account.id, status: "para_revisar" }, headers: auth_headers(member)

    row = json["items"].find { |r| r["item_id"] == item.item_id }
    expect(row["status"]["key"]).to eq("para_revisar")
    expect(row["review"]["label"]).to eq("abaixo da margem mínima")
    expect(row["review"]["blocked_best"]).to include("name" => "Evento", "reason" => "abaixo da margem mínima")
    expect(row["review"]["blocked_best"]["shortfall"]).to include("mínima 24.0%")
    expect(row["review"]["suggested"]).to include("field" => "min_margin_pct")
    expect(json["counts"]["para_revisar"]).to be >= 1

    # marcado para não automatizar: sai da guia Para revisar e da contagem
    MlPromotionSetting.create!(ml_account: account, item_id: item.item_id, automation_enabled: false)
    get "/api/promotions", params: { account_id: account.id, status: "para_revisar" }, headers: auth_headers(member)
    expect(json["items"].map { |r| r["item_id"] }).not_to include(item.item_id)
    expect(json["counts"]["para_revisar"]).to eq(0)
  end

  it "Ciente, nada a ser feito: sai de Para revisar e da contagem até o anúncio sair da revisão; dá para desfazer" do
    company.update!(min_margin_pct: 24)
    ids = lambda do |status|
      get "/api/promotions", params: { account_id: account.id, status: status }, headers: auth_headers(member)
      json["items"].map { |r| r["item_id"] }
    end
    expect(ids.call("para_revisar")).to include(item.item_id)
    before_count = json["counts"]["para_revisar"]

    patch "/api/promotions/items/#{item.item_id}/review_dismissed", params: { account_id: account.id }, headers: auth_headers(member)
    expect(response).to have_http_status(:forbidden)

    patch "/api/promotions/items/#{item.item_id}/review_dismissed", params: { account_id: account.id }, headers: auth_headers(admin)
    expect(json["review_dismissed"]).to be(true)
    expect(ids.call("para_revisar")).not_to include(item.item_id)
    expect(json["counts"]["para_revisar"]).to eq(before_count - 1)
    expect(json["summary"]["to_review"]).to eq(before_count - 1)
    expect(json["counts"]["revisar_ciente"]).to eq(1)
    expect(ids.call("revisar_ciente")).to eq([ item.item_id ])

    # desfazer
    patch "/api/promotions/items/#{item.item_id}/review_dismissed", params: { account_id: account.id, dismissed: false }, headers: auth_headers(admin)
    expect(ids.call("para_revisar")).to include(item.item_id)

    # mudar os limites de um anúncio em revisão também o tira da guia na hora, mesmo que siga fora das regras
    patch "/api/promotions/items/#{item.item_id}/settings", params: { account_id: account.id, limit_mode: "margin", min_margin_pct: 23.5 },
      headers: auth_headers(admin)
    expect(json["status"]["key"]).to eq("para_revisar")
    expect(json["review_dismissed"]).to be(true)
    expect(ids.call("para_revisar")).not_to include(item.item_id)

    # saiu da revisão (agora cabe): a marca é apagada; se voltar a precisar de revisão, reaparece
    patch "/api/promotions/items/#{item.item_id}/settings", params: { account_id: account.id, limit_mode: "margin", min_margin_pct: 5 },
      headers: auth_headers(admin)
    expect(json["status"]["key"]).not_to eq("para_revisar")
    ids.call(nil)
    expect(account.ml_promotion_settings.find_by(item_id: item.item_id).review_dismissed_at).to be_nil
    account.ml_promotion_settings.find_by(item_id: item.item_id).update!(min_margin_pct: nil)
    expect(ids.call("para_revisar")).to include(item.item_id)
  end

  it "Precisa de você: uma fonte só para o Resumo, o contador e os filtros por tipo" do
    company.update!(min_margin_pct: 24)
    # regra em texto antiga não pede mais nada (o campo saiu da tela da regra simples, 09/12/2026)
    MlPromotionSetting.create!(ml_account: account, item_id: sibling.item_id, rules_note: "até 07/12 margem 5")
    get "/api/promotions", params: { account_id: account.id }, headers: auth_headers(member)
    needs = json["summary"]["needs_you"]
    expect(json["counts"]["precisa_voce"]).to eq(needs["total"])
    expect(json["counts"]["precisa_limites"]).to eq(needs["review"])
    expect(json["counts"]).not_to have_key("precisa_regra_texto")

    get "/api/promotions", params: { account_id: account.id, status: "precisa_limites" }, headers: auth_headers(member)
    expect(json["items"].flat_map { |r| r["children"] || [ r ] }.map { |r| r["item_id"] }).to include(item.item_id)
    get "/api/promotions", params: { account_id: account.id, status: "precisa_voce" }, headers: auth_headers(member)
    expect(json["items"].flat_map { |r| r["children"] || [ r ] }.map { |r| r["item_id"] }).to include(item.item_id)
  end

  it "Ciente vale enquanto o anúncio seguir na mesma promoção, e leva às outras variações pedidas" do
    company.update!(min_margin_pct: 24)
    patch "/api/promotions/items/#{item.item_id}/review_dismissed", params: { account_id: account.id, also_item_ids: [ sibling.item_id ] },
      headers: auth_headers(admin)
    expect(json["updated"]).to eq(2)
    setting = account.ml_promotion_settings.find_by(item_id: item.item_id)
    expect(setting.review_dismissed_promo).to eq("SELLER_CAMPAIGN:C-1:")
    expect(account.ml_promotion_settings.find_by(item_id: sibling.item_id).review_dismissed_at).to be_present

    get "/api/promotions", params: { account_id: account.id, status: "precisa_limites" }, headers: auth_headers(member)
    expect(json["items"].flat_map { |r| r["children"] || [ r ] }.map { |r| r["item_id"] }).not_to include(item.item_id)

    # mudou a promoção (outra campanha no lugar): a marca sai e o anúncio pode voltar
    MlPromotionOffer.where(item_id: item.item_id, promotion_id: "C-1").update_all(finish_date: 3.days.from_now)
    get "/api/promotions", params: { account_id: account.id }, headers: auth_headers(member)
    expect(setting.reload.review_dismissed_at).to be_nil
  end

  it "Catálogo para análise manual também aceita Ciente e vai para o filtro Ciente" do
    MlCatalogCheck.create!(ml_account: account, item_id: item.item_id, status: "analise_manual", message: "não ganha")
    get "/api/promotions", params: { account_id: account.id, status: "precisa_catalogo" }, headers: auth_headers(member)
    expect(json["counts"]["precisa_catalogo"]).to eq(1)

    patch "/api/promotions/items/#{item.item_id}/review_dismissed", params: { account_id: account.id }, headers: auth_headers(admin)
    get "/api/promotions", params: { account_id: account.id, status: "revisar_ciente" }, headers: auth_headers(member)
    expect(json["counts"]["precisa_catalogo"]).to eq(0)
    expect(json["items"].flat_map { |r| r["children"] || [ r ] }.map { |r| r["item_id"] }).to eq([ item.item_id ])
  end

  it "Resolvido, aplicar promoção: sem custo avisa e não tenta; com custo aplica a melhor oferta" do
    OlistProduct.where(sku: "SKU-A").delete_all
    post "/api/promotions/items/#{item.item_id}/cost_resolved", params: { account_id: account.id }, headers: auth_headers(admin)
    expect(json["results"].first).to include("ok" => false)
    expect(json["results"].first["message"]).to include("aguarde até 3 minutos")
  end

  it "variações do mesmo produto ficam agrupadas numa linha, e a nota de regras do anúncio é guardada" do
    parent = create(:olist_product, company: company, sku: "PAI", description: "Produto Pai", status: "A", kind: "V", variation_kind: "P")
    OlistProduct.where(company_id: company.id, sku: "SKU-A").update_all(parent_olist_id: parent.olist_id, variation_kind: "V")
    create(:olist_product, company: company, sku: "SKU-B", status: "A", kind: "S", variation_kind: "V", parent_olist_id: parent.olist_id)
    create(:ml_item, ml_account: account, sku: "SKU-B")

    patch "/api/promotions/items/#{item.item_id}/settings",
      params: { account_id: account.id, limit_mode: "margin", rules_note: "  Nunca entrar em relâmpago  ", apply_to_variations: true }, headers: auth_headers(admin)
    expect(json["settings"]["rules_note"]).to eq("Nunca entrar em relâmpago")

    get "/api/promotions", params: { account_id: account.id }, headers: auth_headers(member)

    group = json["items"].find { |r| r["group"] }
    expect(group).to include("title" => "Produto Pai", "sku" => "PAI", "count" => 3, "variations" => 2)
    expect(group["children"].map { |c| c["sku"] }.uniq).to contain_exactly("SKU-A", "SKU-B")
    expect(group["children"].find { |c| c["sku"] == "SKU-B" }["notes"]).to eq("Nunca entrar em relâmpago")
  end

  it "simular agora vai para a fila (só administrador) e o relatório mostra antes e depois" do
    post "/api/promotions/runs", params: { account_id: account.id }, headers: auth_headers(member)
    expect(response).to have_http_status(:forbidden)

    expect {
      post "/api/promotions/runs", params: { account_id: account.id }, headers: auth_headers(admin)
    }.to have_enqueued_job(Ml::PromotionsRoutineJob).with(account.id, admin.id)

    allow(Ml::Sync::Promotions).to receive(:call)
    company.update!(promo_allow_margin_drop: true, promo_margin_drop_tolerance: 5)
    run = Painel::PromotionRoutine.call(account, mode: "simulation", trigger: "manual")
    get "/api/promotions/runs/#{run.id}", params: { account_id: account.id }, headers: auth_headers(member)

    # a melhor seria ajustar o preço da campanha atual: a rotina não faz isso (só sem promoção ou campanha do ML melhor)
    row = json["rows"].find { |r| r["item_id"] == item.item_id }
    expect(row).to include("changes" => false, "ok" => true)
    expect(row["reason"]).to include("não ajusta o preço")
    expect(row["before"]["price"]).to eq(90.0)
    get "/api/promotions/runs", params: { account_id: account.id }, headers: auth_headers(member)
    expect(json["routine"]).to eq("enabled" => false, "mode" => "simulation")
    expect(json["runs"].first["mode_label"]).to eq("Simulação")
  end

  it "não automatizar: marca o anúncio e o SKU, mostra na aba própria e tira do lote, sem apagar os limites" do
    MlPromotionSetting.create!(ml_account: account, item_id: item.item_id, min_margin_pct: 12)

    patch "/api/promotions/items/#{item.item_id}/automation",
      params: { account_id: account.id, enabled: false, apply_to_sku: true }, headers: auth_headers(admin)

    expect(response).to have_http_status(:ok)
    expect(json["updated"]).to eq(2)
    expect(MlPromotionSetting.find_by(item_id: item.item_id)).to have_attributes(automation_enabled: false, min_margin_pct: 12)
    expect(MlPromotionSetting.find_by(item_id: sibling.item_id).automation_enabled).to be false

    get "/api/promotions", params: { account_id: account.id, status: "nao_automatizados" }, headers: auth_headers(member)
    expect(json["counts"]["nao_automatizados"]).to eq(2)
    expect(json["items"].map { |r| r["item_id"] }).to contain_exactly(item.item_id, sibling.item_id)
    expect(json["items"].find { |r| r["item_id"] == item.item_id }["best"]).to be_present # a melhor oferta segue sugerida

    post "/api/promotions/apply_best", params: { account_id: account.id, item_ids: [ item.item_id ] }, headers: auth_headers(admin)
    expect(response).to have_http_status(:unprocessable_entity)
  end

  it "para revisar mostra a oferta cabível: o desconto próprio no preço da mínima, mesmo que suba o preço" do
    company.update!(min_margin_pct: 22) # hoje: 90 (19,4%); o Evento a 90 dá 21,7%; a mínima pede 94,34 no desconto próprio (sobe o preço)

    get "/api/promotions", params: { account_id: account.id, status: "para_revisar" }, headers: auth_headers(member)

    row = json["items"].find { |r| r["item_id"] == item.item_id }
    expect(row["status"]["key"]).to eq("para_revisar")
    expect(row["review"]["fitting"]).to include("type" => "PRICE_DISCOUNT", "valid" => true, "price" => 94.34)
    expect(row["review"]["fitting"]["soft_reason"]).to start_with("aumentaria o preço de R$ 90,00 para R$ 94,34")
  end

  it "aplicar às variações leva só o anúncio equivalente de cada variação; com o SKU junto, todos os anúncios delas" do
    parent = create(:olist_product, company: company, sku: "PAI", status: "A", kind: "V", variation_kind: "P")
    OlistProduct.where(company_id: company.id, sku: "SKU-A").update_all(parent_olist_id: parent.olist_id, variation_kind: "V")
    create(:olist_product, company: company, sku: "SKU-B", status: "A", kind: "S", variation_kind: "V", parent_olist_id: parent.olist_id)
    item.update!(title: "Base Stick Pele Multifuncional Br19 - Rosado")
    twin = create(:ml_item, ml_account: account, sku: "SKU-B", title: "Base Stick Pele Multifuncional Br42 - Oliva")
    other = create(:ml_item, ml_account: account, sku: "SKU-B", title: "Boca Rosa Base Bastão Vegana 3 Em 1 Br42 - Oliva")
    allow(Painel::PromotionActions).to receive(:apply).and_return(Painel::PromotionActions::Result.new(ok: true, message: "ok"))

    get "/api/promotions/items/#{item.item_id}", params: { account_id: account.id }, headers: auth_headers(member)
    expect(json["variation_items"].map { |v| v["item_id"] }).to eq([ twin.item_id ])
    expect(json["variation_total"]).to eq(2)

    post "/api/promotions/items/#{item.item_id}/apply", params: { account_id: account.id, promotion_id: "P-2", promotion_type: "DEAL", also_variations: true }, headers: auth_headers(admin)
    expect(Ml::PromotionsApplyJob).to have_been_enqueued.with(account.id, [ twin.item_id ], admin.id, anything)

    post "/api/promotions/items/#{item.item_id}/apply", params: { account_id: account.id, promotion_id: "P-2", promotion_type: "DEAL", also_variations: true, also_sku: true }, headers: auth_headers(admin)
    expect(Ml::PromotionsApplyJob).to have_been_enqueued.with(account.id, match_array([ sibling.item_id, twin.item_id, other.item_id ]), admin.id, anything)
  end

  it "filtro Catálogo: ganhando ou perdendo, o preço para ganhar e a oferta que chega nele" do
    item.update!(catalog_listing: true, catalog_status: "competing", catalog_price_to_win: 85, catalog_winner_price: 86)

    get "/api/promotions", params: { account_id: account.id, status: "catalogo" }, headers: auth_headers(member)

    expect(json["counts"]).to include("catalogo" => 1, "catalogo_perdendo" => 1)
    expect(json["items"].map { |r| r["item_id"] }).to eq([ item.item_id ])
    info = json["items"].first["catalog_info"]
    expect(info).to include("state" => "perdendo", "price_to_win" => 85.0, "price_today" => 90.0)
    expect(info["suggestion"]).to include("price" => 85.0)
  end
  describe "guia Sem promoção (16/12/2026)" do
    it "lista só os anúncios sem promoção, com o motivo; o Ciente tira da guia e leva para Ciente" do
      company.update!(promo_allow_margin_drop: true, promo_margin_drop_tolerance: 50)
      get "/api/promotions", params: { account_id: account.id, status: "sem_promo" }, headers: auth_headers(member)

      ids = json["items"].flat_map { |r| r["group"] ? r["children"] : [ r ] }.map { |r| r["item_id"] }
      expect(ids).to eq([ sibling.item_id ])
      expect(json["counts"]["sem_promo"]).to eq(1)
      row = json["items"].first
      expect(row["no_promo"]).to include("code" => "proxima_rodada")
      expect(row["no_promo"]["text"]).to include("a rotina aplica na próxima rodada")

      patch "/api/promotions/items/#{sibling.item_id}/review_dismissed", params: { account_id: account.id }, headers: auth_headers(admin)
      get "/api/promotions", params: { account_id: account.id, status: "sem_promo" }, headers: auth_headers(member)
      expect(json["items"]).to be_empty
      expect(json["counts"]["revisar_ciente"]).to eq(1)
    end

    it "sem oferta que caiba: explica os limites e deixa aplicar mesmo assim" do
      get "/api/promotions", params: { account_id: account.id, status: "sem_promo" }, headers: auth_headers(member)

      np = json["items"].first["no_promo"]
      expect(np["code"]).to eq("limites")
      expect(np["text"]).to include("Nenhuma oferta cabe nos seus limites (reduziria o lucro")
      expect(np["blocked"]).to include("type" => "PRICE_DISCOUNT")
    end

    it "aplicar melhor oferta e mesmo assim: cada anúncio pela sua regra, e quem já tem promoção é pulado (só administrador)" do
      calls = []
      allow(Painel::PromotionActions).to receive(:apply) do |_acc, id, **kw|
        calls << [ id, kw[:target] ]
        Painel::PromotionActions::Result.new(ok: true, message: "Entrou.")
      end

      post "/api/promotions/items/#{sibling.item_id}/no_promo_apply", params: { account_id: account.id, mode: "best" }, headers: auth_headers(member)
      expect(response).to have_http_status(:forbidden)

      company.update!(promo_allow_margin_drop: true, promo_margin_drop_tolerance: 50)

      post "/api/promotions/items/#{sibling.item_id}/no_promo_apply",
        params: { account_id: account.id, mode: "best", also_item_ids: [ item.item_id ] }, headers: auth_headers(admin)
      expect(json["results"].map { |r| [ r["item_id"], r["ok"] ] }).to eq([ [ sibling.item_id, true ], [ item.item_id, false ] ])
      expect(json["results"].last["message"]).to include("Já está numa promoção")
      expect(calls).to eq([ [ sibling.item_id, nil ] ])

      company.update!(promo_allow_margin_drop: false)
      calls.clear
      post "/api/promotions/items/#{sibling.item_id}/no_promo_apply", params: { account_id: account.id, mode: "best" }, headers: auth_headers(admin)
      expect(json["results"].first).to include("ok" => false)
      expect(calls).to be_empty

      post "/api/promotions/items/#{sibling.item_id}/no_promo_apply", params: { account_id: account.id, mode: "force" }, headers: auth_headers(admin)
      expect(json["results"].first).to include("ok" => true)
      expect(calls.first.last).to include(promotion_type: "PRICE_DISCOUNT", action: "aderir", force: true)
    end
  end
end
