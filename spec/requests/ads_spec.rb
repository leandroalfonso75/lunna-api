require "rails_helper"

RSpec.describe "/api/ads", type: :request do
  include ActiveJob::TestHelper

  let(:company) { create(:company) }
  let(:member) { create(:user, company: company) }
  let(:admin) { create(:user, :admin, company: company) }
  let(:account) { create(:ml_account, company: company) }

  def campaign(id, name: "Camp #{id}", status: "active", acos_target: 10.0)
    MlAdCampaign.create!(ml_account_id: account.id, campaign_id: id, name: name, status: status, strategy: "PROFITABILITY",
      acos_target: acos_target, daily_budget: 50)
  end

  def day(campaign_id, date, cost:, amount:, clicks: 10, prints: 1000, units: 1)
    MlAdDailyMetric.create!(ml_account_id: account.id, campaign_id: campaign_id, date: date, cost: cost, total_amount: amount,
      clicks: clicks, prints: prints, units: units)
  end

  def ad(item_id, campaign_id, metrics, title: "Produto #{item_id}", status: "active", family: nil)
    MlAdItem.create!(ml_account_id: account.id, item_id: item_id, campaign_id: campaign_id, title: title, status: status, price: 50,
      metrics: { "30d" => metrics, "7d" => metrics, "90d" => metrics }, synced_at: Time.current,
      family_id: family&.first, family_name: family&.last)
  end

  it "resumo, campanhas e série diária, com as métricas recalculadas (ACOS, ROAS, CTR, CPC, conversão)" do
    campaign(1)
    campaign(2, acos_target: 5.0)
    day(1, Date.current - 1, cost: 10, amount: 200, clicks: 50, prints: 5000, units: 4)
    day(2, Date.current - 2, cost: 30, amount: 300, clicks: 50, prints: 5000, units: 6)

    get "/api/ads", params: { account_id: account.id }, headers: auth_headers(member)

    expect(response).to have_http_status(:ok)
    expect(numeric_strings(json)).to be_empty
    expect(json["summary"]).to include("cost" => 40.0, "total_amount" => 500.0, "acos" => 8.0, "roas" => 12.5, "clicks" => 100,
      "prints" => 10_000, "ctr" => 1.0, "cpc" => 0.4, "cvr" => 10.0, "units" => 10)
    by_name = json["campaigns"].to_h { |c| [ c["name"], c ] }
    expect(by_name["Camp 1"]).to include("acos_state" => "ok")        # ACOS 5 ≤ meta 10
    expect(by_name["Camp 2"]).to include("acos_state" => "bad")       # ACOS 10 > meta 5 × 1,2
    expect(json["daily"].size).to eq(30)
    expect(json["daily"].sum { |d| d["cost"] }).to eq(40.0)
  end

  it "período muda o recorte e compara com o período anterior quando há dados" do
    campaign(1)
    day(1, Date.current - 2, cost: 10, amount: 100)
    day(1, Date.current - 20, cost: 50, amount: 100)
    day(1, Date.current - 40, cost: 7, amount: 100)

    get "/api/ads", params: { account_id: account.id, period: "7d" }, headers: auth_headers(member)
    expect(json["summary"]["cost"]).to eq(10.0)

    get "/api/ads", params: { account_id: account.id, period: "30d" }, headers: auth_headers(member)
    expect(json["summary"]["cost"]).to eq(60.0)
    expect(json["previous"]["cost"]).to eq(7.0)
  end

  it "hoje e ontem mostram só o dia, com comparação com o dia anterior" do
    campaign(1)
    day(1, Date.current, cost: 4, amount: 40)
    day(1, Date.current - 1, cost: 10, amount: 100)
    day(1, Date.current - 2, cost: 8, amount: 80)

    get "/api/ads", params: { account_id: account.id, period: "today" }, headers: auth_headers(member)
    expect(json["period"]).to include("preset" => "today", "days" => 1)
    expect(json["summary"]["cost"]).to eq(4.0)
    expect(json["previous"]["cost"]).to eq(10.0)
    expect(json["daily"].size).to eq(1)

    get "/api/ads", params: { account_id: account.id, period: "yesterday" }, headers: auth_headers(member)
    expect(json["period"]).to include("preset" => "yesterday", "days" => 1)
    expect(json["summary"]["cost"]).to eq(10.0)
    expect(json["previous"]["cost"]).to eq(8.0)
  end

  it "datas escolhidas: recorte pelo período e limite de 90 dias" do
    campaign(1)
    day(1, Date.current - 5, cost: 10, amount: 100)
    day(1, Date.current - 6, cost: 3, amount: 30)
    day(1, Date.current - 20, cost: 50, amount: 500)

    get "/api/ads", params: { account_id: account.id, from: (Date.current - 6).iso8601, to: (Date.current - 5).iso8601 },
      headers: auth_headers(member)
    expect(json["period"]).to include("preset" => "custom", "days" => 2)
    expect(json["summary"]["cost"]).to eq(13.0)

    get "/api/ads", params: { account_id: account.id, from: (Date.current - 300).iso8601, to: Date.current.iso8601 },
      headers: auth_headers(member)
    expect(json["period"]["days"]).to eq(90)
  end

  it "anúncios de um período que não está guardado (hoje, ontem, datas) são consultados no Mercado Livre na hora" do
    campaign(1)
    ad("MLB1", 1, { "cost" => 999.0 }, title: "Batom")
    allow(Ml::OAuth).to receive(:refresh!)
    allow(Ml::Sync::Ads).to receive(:live_items)
      .and_return({ "MLB1" => { "cost" => 7.0, "total_amount" => 70.0, "units_quantity" => 1, "clicks" => 3, "prints" => 90 } })

    get "/api/ads/items", params: { account_id: account.id, period: "today" }, headers: auth_headers(member)

    expect(json).to include("live" => true, "live_error" => false, "window" => "custom")
    expect(json["items"].first["metrics"]).to include("cost" => 7.0, "total_amount" => 70.0, "acos" => 10.0)
    expect(Ml::Sync::Ads).to have_received(:live_items).once
  end

  it "se o Mercado Livre não responder, os anúncios vêm zerados e a resposta avisa" do
    campaign(1)
    ad("MLB1", 1, { "cost" => 999.0 })
    allow(Ml::OAuth).to receive(:refresh!)
    allow(Ml::Sync::Ads).to receive(:live_items).and_return(nil)

    get "/api/ads/items", params: { account_id: account.id, period: "yesterday" }, headers: auth_headers(member)

    expect(json).to include("live" => true, "live_error" => true)
    expect(json["items"].first["metrics"]["cost"]).to eq(0.0)
  end

  it "com os dias do período lidos, o gasto do anúncio vem das linhas diárias (igual a Vendas) e mostra as vendas reais" do
    campaign(1)
    ad("MLB1", 1, { "cost" => 43.3, "units_quantity" => 4, "total_amount" => 917.96, "organic_units_quantity" => 2 })
    (0..6).each { |i| MlAdDaySync.create!(ml_account_id: account.id, date: Date.current - i, fetched_at: Time.current) }
    [ [ 0, 6.55, 1 ], [ 1, 5.83, 0 ], [ 3, 5.27, 2 ], [ 6, 5.58, 1 ] ].each do |ago, cost, units|
      MlAdItemDaily.create!(ml_account_id: account.id, item_id: "MLB1", campaign_id: 1, date: Date.current - ago, cost: cost, clicks: 10, prints: 1000,
                            total_amount: units * 243.31, units: units)
    end
    { 1 => [ "paid", 1 ], 2 => [ "paid", 1 ], 3 => [ "cancelled", 1 ] }.each do |id, (status, qty)|
      MlOrder.create!(order_id: id, ml_account: account, status: status, date_created: 2.days.ago, total_amount: 242.44)
      MlOrderItem.create!(order_id: id, item_id: "MLB1", sku: "S", title: "Secador", quantity: qty, unit_price: 242.44, sale_fee: 1)
    end
    MlOrder.create!(order_id: 4, ml_account: account, status: "paid", date_created: 10.days.ago, total_amount: 242.44) # fora do período
    MlOrderItem.create!(order_id: 4, item_id: "MLB1", sku: "S", title: "Secador", quantity: 1, unit_price: 242.44, sale_fee: 1)

    get "/api/ads/items", params: { account_id: account.id, period: "7d" }, headers: auth_headers(member)

    m = json["items"].first["metrics"]
    expect(json["daily"]).to be(true)
    expect(m).to include("cost" => 23.23, "units" => 4, "real_units" => 2, "cost_per_real_sale" => 11.62)
    expect(m["organic_units"]).to eq(2) # a divisão orgânica segue a do ML
    expect(json["totals"]).to include("real_units" => 2, "cost_per_real_sale" => 11.62)
  end

  it "se algum dia do período ainda não foi lido, a lista usa o total do ML (sem misturar)" do
    campaign(1)
    ad("MLB1", 1, { "cost" => 43.3, "units_quantity" => 4 })
    MlAdItemDaily.create!(ml_account_id: account.id, item_id: "MLB1", campaign_id: 1, date: Date.current, cost: 6.55, clicks: 1, prints: 1, total_amount: 0, units: 0)

    get "/api/ads/items", params: { account_id: account.id, period: "7d" }, headers: auth_headers(member)

    expect(json["daily"]).to be(false)
    expect(json["items"].first["metrics"]).to include("cost" => 43.3, "real_units" => 0, "cost_per_real_sale" => nil)
  end

  it "7, 30 e 90 dias usam as janelas guardadas, sem chamar o Mercado Livre" do
    campaign(1)
    ad("MLB1", 1, { "cost" => 5.0 })
    allow(Ml::Sync::Ads).to receive(:live_items)

    get "/api/ads/items", params: { account_id: account.id, period: "30d" }, headers: auth_headers(member)

    expect(json).to include("live" => false, "window" => "30d")
    expect(Ml::Sync::Ads).not_to have_received(:live_items)
  end

  it "campanha sem venda fica com ACOS nulo, sem dividir por zero" do
    campaign(1)
    day(1, Date.current - 1, cost: 10, amount: 0, clicks: 0, units: 0)

    get "/api/ads", params: { account_id: account.id }, headers: auth_headers(member)

    expect(json["summary"]).to include("acos" => nil, "cvr" => nil, "cpc" => nil)
    expect(json["campaigns"].first["acos_state"]).to eq("bad")
  end

  it "lista de anúncios: filtros, busca, ordenação, sinais e totais" do
    campaign(1, acos_target: 10.0)
    campaign(2, status: "paused")
    ad("MLB1", 1, { "cost" => 100.0, "total_amount" => 2000.0, "units_quantity" => 20, "clicks" => 100, "prints" => 1000 }, title: "Batom Rosa")
    ad("MLB2", 1, { "cost" => 50.0, "total_amount" => 0.0, "units_quantity" => 0, "clicks" => 40, "prints" => 900 }, title: "Gloss")
    ad("MLB3", 1, { "cost" => 30.0, "total_amount" => 150.0, "units_quantity" => 2, "clicks" => 30, "prints" => 500 }, title: "Base")
    ad("MLB4", 2, { "cost" => 0.0 }, title: "Rímel", status: "paused")

    get "/api/ads/items", params: { account_id: account.id, sort: "cost" }, headers: auth_headers(member)
    expect(json["items"].map { |i| i["item_id"] }).to eq(%w[MLB1 MLB2 MLB3 MLB4])
    expect(json["totals"]).to include("cost" => 180.0, "total_amount" => 2150.0)
    expect(json["flags"]).to include("sem_venda" => 1, "bom" => 1, "acos_alto" => 1)
    first = json["items"].first
    expect(first["flag"]).to include("key" => "bom")
    expect(first["metrics"]).to include("acos" => 5.0, "roas" => 20.0)

    get "/api/ads/items", params: { account_id: account.id, campaign_id: 2 }, headers: auth_headers(member)
    expect(json["items"].map { |i| i["item_id"] }).to eq([ "MLB4" ])

    get "/api/ads/items", params: { account_id: account.id, q: "gloss" }, headers: auth_headers(member)
    expect(json["items"].map { |i| i["item_id"] }).to eq([ "MLB2" ])

    get "/api/ads/items", params: { account_id: account.id, flag: "sem_venda" }, headers: auth_headers(member)
    expect(json["items"].map { |i| i["item_id"] }).to eq([ "MLB2" ])

    get "/api/ads/items", params: { account_id: account.id, sort: "acos", dir: "asc" }, headers: auth_headers(member)
    expect(json["items"].map { |i| i["item_id"] }.first(2)).to eq(%w[MLB1 MLB3]) # sem ACOS vai para o fim
  end

  describe "agrupamento pelo anúncio pai (27/12/2026)" do
    let(:base) { [ "7268480928644050", "Base Stick Multifuncional" ] }

    before do
      campaign(1, acos_target: 10.0)
      campaign(2)
      ad("MLB11", 1, { "cost" => 30.0, "total_amount" => 600.0, "units_quantity" => 6, "clicks" => 60, "prints" => 3000 }, title: "Base Stick BR47", family: base)
      ad("MLB12", 1, { "cost" => 20.0, "total_amount" => 0.0, "units_quantity" => 0, "clicks" => 40, "prints" => 1000 }, title: "Base Stick BR10", family: base, status: "paused")
      ad("MLB13", 2, { "cost" => 5.0, "total_amount" => 100.0, "units_quantity" => 1, "clicks" => 5, "prints" => 100 }, title: "Base Stick catálogo", family: base)
      ad("MLB20", 1, { "cost" => 40.0, "total_amount" => 400.0, "units_quantity" => 4, "clicks" => 20, "prints" => 400 }, title: "Gloss", family: [ "999", "Gloss" ])
      ad("MLB30", 1, { "cost" => 10.0, "total_amount" => 50.0, "units_quantity" => 1, "clicks" => 10, "prints" => 100 }, title: "Rímel")
      create(:ml_item, ml_account: account, item_id: "MLB12", sku: "BASE-BR10")
    end

    it "uma linha por pai e campanha, com as métricas somadas e as derivadas recalculadas sobre as somas" do
      get "/api/ads/items", params: { account_id: account.id, sort: "cost" }, headers: auth_headers(member)

      expect(json["items"].map { |i| i["key"] }).to eq([ "7268480928644050:1", "MLB20", "MLB30", "MLB13" ])
      expect(json["total"]).to eq(4)
      expect(json["ads_total"]).to eq(5)
      parent = json["items"].first
      expect(parent).to include("group" => true, "title" => "Base Stick Multifuncional", "variations_count" => 2, "status" => "active", "item_id" => nil)
      expect(parent["metrics"]).to include("cost" => 50.0, "total_amount" => 600.0, "units" => 6, "clicks" => 100, "prints" => 4000,
        "acos" => 8.33, "roas" => 12.0, "ctr" => 2.5, "cpc" => 0.5, "cvr" => 6.0)
      expect(parent["flag"]).to include("key" => "bom")
      expect(parent["variations"].map { |v| v["item_id"] }).to eq(%w[MLB11 MLB12])
      expect(parent["variations"].last["metrics"]).to include("cost" => 20.0, "acos" => nil)
      expect(parent["skus"]).to include("BASE-BR10")
      # família com um anúncio só nesta campanha (catálogo em outra) e anúncio sem família: linha simples
      expect(json["items"].find { |i| i["key"] == "MLB13" }).to include("group" => false, "variations_count" => 1, "variations" => [])
      expect(json["items"].find { |i| i["key"] == "MLB30" }).to include("group" => false, "family_id" => nil)
      expect(json["totals"]).to include("cost" => 105.0, "total_amount" => 1150.0)
    end

    it "busca por MLB, SKU ou título de uma variação encontra o pai e marca a variação; filtros e paginação valem por pai" do
      get "/api/ads/items", params: { account_id: account.id, q: "base-br10" }, headers: auth_headers(member)
      expect(json["items"].map { |i| i["key"] }).to eq([ "7268480928644050:1" ])
      expect(json["items"].first["matched_item_ids"]).to eq([ "MLB12" ])
      expect(json["items"].first["variations"].first["item_id"]).to eq("MLB12") # a encontrada vem primeiro

      get "/api/ads/items", params: { account_id: account.id, q: "MLB11" }, headers: auth_headers(member)
      expect(json["items"].first["matched_item_ids"]).to eq([ "MLB11" ])
      expect(json["items"].first["metrics"]["cost"]).to eq(50.0) # métricas continuam as do pai inteiro

      get "/api/ads/items", params: { account_id: account.id, q: "multifuncional" }, headers: auth_headers(member)
      expect(json["items"].map { |i| i["key"] }).to eq([ "7268480928644050:1" ])
      expect(json["items"].first["matched_item_ids"]).to eq([])

      get "/api/ads/items", params: { account_id: account.id, status: "paused" }, headers: auth_headers(member)
      expect(json["items"]).to eq([]) # o pai tem variação ativa: é ativo

      get "/api/ads/items", params: { account_id: account.id, campaign_id: 2 }, headers: auth_headers(member)
      expect(json["items"].map { |i| i["key"] }).to eq([ "MLB13" ])

      get "/api/ads/items", params: { account_id: account.id, sort: "acos", dir: "asc", per_page: 25, page: 1 }, headers: auth_headers(member)
      expect(json["items"].first["key"]).to eq("MLB13") # ACOS 5% < 8,33% do pai
      expect(json["flags"].values.sum).to be <= 4
    end
  end

  describe "coluna Campanha (29/12/2026)" do
    before do
      campaign(1, name: "Maquiagens")
      campaign(2, name: "Catálogo")
      ad("MLB11", 1, { "cost" => 30.0 }, family: [ "F1", "Base" ])
      ad("MLB12", 1, { "cost" => 20.0 }, family: [ "F1", "Base" ])
      ad("MLB13", 2, { "cost" => 5.0 }, family: [ "F1", "Base" ])
      ad("MLB20", 2, { "cost" => 40.0 }, title: "Gloss")
      ad("MLB30", 1, { "cost" => 10.0 }, title: "Rímel")
    end

    it "ordena pela campanha (nome e, dentro dela, maior investimento) e avisa a família que está em outra campanha" do
      get "/api/ads/items", params: { account_id: account.id, sort: "campaign", dir: "asc" }, headers: auth_headers(member)

      expect(json["sort"]).to eq("campaign")
      expect(json["items"].map { |i| i["key"] }).to eq([ "MLB20", "MLB13", "F1:1", "MLB30" ])
      parent = json["items"].find { |i| i["key"] == "F1:1" }
      expect(parent["campaign"]).to include("id" => 1, "name" => "Maquiagens")
      expect(parent["other_campaigns"]).to eq([ { "id" => 2, "name" => "Catálogo", "status" => "active", "status_label" => "Ativa" } ])
      expect(json["items"].find { |i| i["key"] == "MLB13" }["other_campaigns"].map { |c| c["name"] }).to eq([ "Maquiagens" ])
      expect(json["items"].find { |i| i["key"] == "MLB30" }["other_campaigns"]).to eq([])

      get "/api/ads/items", params: { account_id: account.id, sort: "campaign", dir: "desc" }, headers: auth_headers(member)
      expect(json["items"].map { |i| i["key"] }).to eq([ "F1:1", "MLB30", "MLB20", "MLB13" ])

      # filtrando por uma campanha, o aviso continua mostrando a outra
      get "/api/ads/items", params: { account_id: account.id, campaign_id: 1 }, headers: auth_headers(member)
      expect(json["items"].find { |i| i["key"] == "F1:1" }["other_campaigns"].map { |c| c["name"] }).to eq([ "Catálogo" ])
    end
  end

  describe "GET /api/ads/campaigns/:id/weekly" do
    let(:today) { Date.new(2026, 12, 27) }
    let(:base) { [ "F1", "Base Stick" ] }

    def item_day(item_id, date, cost:, amount:, units: 1, campaign_id: 1)
      MlAdItemDaily.create!(ml_account_id: account.id, item_id: item_id, campaign_id: campaign_id, date: date, cost: cost, clicks: 10, prints: 100,
                            total_amount: amount, units: units)
    end

    def order(id, item_id, at, qty, price, status: "paid")
      MlOrder.create!(order_id: id, ml_account: account, status: status, date_created: at, total_amount: qty * price)
      MlOrderItem.create!(order_id: id, item_id: item_id, sku: "S", title: "x", quantity: qty, unit_price: price, sale_fee: 1)
    end

    before do
      campaign(1)
      ad("MLB1", 1, {}, family: base)
      ad("MLB2", 1, {}, family: base)
      ad("MLB3", 1, {}, title: "Rímel")
      ad("MLB4", 9, {}, title: "Em outra campanha")
      (0..34).each { |i| MlAdDaySync.create!(ml_account_id: account.id, date: today - i, fetched_at: Time.current) }
      day(1, today - 30, cost: 10, amount: 100)      # semana antes da 1ª (só para a seta)
      day(1, today - 25, cost: 20, amount: 200)      # 28/21 dias
      day(1, today - 10, cost: 30, amount: 300)      # 14/7 dias
      day(1, today, cost: 15, amount: 0)             # 7/0 dias
      item_day("MLB1", today - 25, cost: 12, amount: 200)
      item_day("MLB2", today - 25, cost: 8, amount: 0, units: 0)
      item_day("MLB3", today - 10, cost: 30, amount: 300)
      item_day("MLB1", today, cost: 15, amount: 0, units: 0)
      item_day("MLB4", today - 10, cost: 99, amount: 999, campaign_id: 9) # gasto noutra campanha: não entra
      order(1, "MLB1", Time.zone.local(2026, 12, 2, 10), 2, 200.0)
      order(2, "MLB2", Time.zone.local(2026, 12, 3, 10), 1, 200.0)
      order(3, "MLB3", Time.zone.local(2026, 12, 17, 10), 3, 500.0)
      order(4, "MLB3", Time.zone.local(2026, 12, 17, 11), 1, 500.0, status: "cancelled")
      order(5, "MLB4", Time.zone.local(2026, 12, 17, 12), 1, 900.0)
    end

    it "4 semanas de 7 dias até hoje e o total de 28 dias, com ACOS, ROAS, TACOS e a seta do investimento" do
      travel_to(Time.zone.local(2026, 12, 27, 15)) do
        get "/api/ads/campaigns/1/weekly", params: { account_id: account.id }, headers: auth_headers(member)
      end

      expect(response).to have_http_status(:ok)
      expect(json["weeks"].map { |w| w["label"] }).to eq([ "28 / 21 dias", "21 / 14 dias", "14 / 7 dias", "7 / 0 dias" ])
      expect(json["weeks"].first).to include("from" => "2026-11-30", "to" => "2026-12-06")
      expect(json["weeks"].last).to include("from" => "2026-12-21", "to" => "2026-12-27")
      expect(json["total"]).to include("label" => "28 dias", "from" => "2026-11-30", "to" => "2026-12-27")
      expect(json).to include("days_missing" => 0, "tacos_available" => true)

      weeks = json["summary"]["weeks"]
      expect(weeks.map { |w| w["cost"] }).to eq([ 20.0, 0.0, 30.0, 15.0 ])
      expect(weeks.map { |w| w["trend"] }).to eq([ "up", "down", "up", "down" ])
      expect(weeks.first).to include("total_amount" => 200.0, "acos" => 10.0, "roas" => 10.0, "revenue" => 600.0, "tacos" => 3.33)
      expect(weeks[2]).to include("revenue" => 1500.0, "tacos" => 2.0) # pedido cancelado e anúncio de outra campanha fora
      expect(weeks.last).to include("acos" => nil, "roas" => 0.0, "tacos" => nil) # gastou sem faturar: TACOS "—"
      expect(json["summary"]["total"]).to include("cost" => 65.0, "total_amount" => 500.0, "revenue" => 2100.0, "tacos" => 3.1)

      expect(json["rows"].map { |r| r["key"] }).to eq(%w[F1 MLB3])
      parent = json["rows"].first
      expect(parent).to include("group" => true, "title" => "Base Stick", "variations_count" => 2)
      expect(parent["weeks"].first).to include("cost" => 20.0, "total_amount" => 200.0, "revenue" => 600.0, "tacos" => 3.33)
      expect(parent["total"]["cost"]).to eq(35.0)
      expect(parent["variations"].map { |v| v["item_id"] }).to eq(%w[MLB1 MLB2])
      expect(parent["variations"].first["weeks"].first).to include("cost" => 12.0, "revenue" => 400.0, "tacos" => 3.0)
      expect(json["rows"].last).to include("group" => false, "item_id" => "MLB3", "variations" => [])
    end

    it "campanha de outra conta ou inexistente é 404" do
      get "/api/ads/campaigns/9/weekly", params: { account_id: account.id }, headers: auth_headers(member)
      expect(response).to have_http_status(:not_found)
    end

    it "em Todas as contas usa a conta dona da campanha" do
      travel_to(Time.zone.local(2026, 12, 27, 15)) do
        get "/api/ads/campaigns/1/weekly", params: { account_id: "all" }, headers: auth_headers(member)
      end
      expect(response).to have_http_status(:ok)
      expect(json["summary"]["total"]["cost"]).to eq(65.0)
    end
  end

  it "anúncio de campanha que não existe mais aparece como encerrada" do
    ad("MLB9", 999, { "cost" => 1.0 })

    get "/api/ads/items", params: { account_id: account.id }, headers: auth_headers(member)

    expect(json["items"].first["campaign"]).to include("name" => "Campanha encerrada")
  end

  it "conta de outra empresa é 404 e exige login" do
    other = create(:ml_account)
    get "/api/ads", params: { account_id: other.id }, headers: auth_headers(member)
    expect(response).to have_http_status(:not_found)

    get "/api/ads", params: { account_id: account.id }
    expect(response).to have_http_status(:unauthorized)
  end

  it "só administrador pede a leitura de novo (job na fila)" do
    post "/api/ads/sync", params: { account_id: account.id }, headers: auth_headers(member)
    expect(response).to have_http_status(:forbidden)

    expect do
      post "/api/ads/sync", params: { account_id: account.id }, headers: auth_headers(admin)
    end.to have_enqueued_job(Ml::AdsSyncJob).with(account.id)
    expect(response).to have_http_status(:accepted)
  end

  it "período mês até hoje: do dia 1º do mês corrente até hoje" do
    travel_to(Time.find_zone("America/Sao_Paulo").parse("2026-10-30 15:00")) do
      get "/api/ads", params: { account_id: account.id, period: "mtd" }, headers: auth_headers(member)
    end

    expect(response).to have_http_status(:ok)
    expect(json["period"]["preset"]).to eq("mtd")
    expect(json["period"]["from"]).to start_with("2026-10-01")
    expect(json["period"]["to"]).to start_with("2026-10-30")
  end

  describe "GET /api/ads/analysis" do
    def item_day(item_id, campaign_id, date, cost:, amount:, clicks: 10, prints: 1000, units: 1)
      MlAdItemDaily.create!(ml_account_id: account.id, item_id: item_id, campaign_id: campaign_id, date: date, cost: cost, total_amount: amount,
        clicks: clicks, prints: prints, units: units)
    end

    it "ROAS Objetivo do vendedor ligado: família lucrativa mas abaixo do alvo vira ação de subir o ROAS Objetivo" do
      account.update!(ads_roas_target_enabled: true, ads_roas_target: 25)
      campaign(1, name: "Modelador")
      yesterday = Date.current - 1
      ad("MLB31", 1, {}, title: "Modelador").update!(family_id: "F31", family_name: "Modelador", date_created: 90.days.ago)
      item_day("MLB31", 1, yesterday, cost: 50, amount: 500, clicks: 100, prints: 5000, units: 8)

      get "/api/ads/analysis", params: { account_id: account.id }, headers: auth_headers(member)

      expect(json["rules"]["roas_goal"]).to eq(25.0)
      fam = json["families"].find { |f| f["key"] == "F31" }
      expect(fam["signals"].map { |x| x["type"] }).to include("abaixo_do_roas_objetivo")
      entry = (json["queue"] + json["next_round"]).find { |q| q["signal"] == "abaixo_do_roas_objetivo" }
      expect(entry["action"]).to include("até 25")
      expect(entry["plan"]["path"].last).to eq("25")
      expect(entry["steps"].join).to include("degrau")
      expect(entry["value"]).to eq(30.0) # 50 − 500/25

      # objetivo da campanha 16 com ROAS praticado de 21,6: os degraus partem do objetivo (16 → 20 → 25), nunca 16 → 25 direto
      MlAdCampaign.where(campaign_id: 1).update_all(roas_target: 16)
      item_day("MLB31", 1, yesterday - 1, cost: 50, amount: 580, clicks: 100, prints: 5000, units: 8)
      get "/api/ads/analysis", params: { account_id: account.id }, headers: auth_headers(member)
      entry = (json["queue"] + json["next_round"]).find { |q| q["signal"] == "abaixo_do_roas_objetivo" }
      expect(entry["plan"]).to include("current" => "16", "next" => "20", "path" => [ "20", "25" ])
      expect(entry["steps"].join).to include("de 16 para 20").and include("Não pule direto para 25")

      # a um degrau do alvo (objetivo 22): vai direto para 25 e o texto não diz "não pule direto"
      MlAdCampaign.where(campaign_id: 1).update_all(roas_target: 22)
      get "/api/ads/analysis", params: { account_id: account.id }, headers: auth_headers(member)
      entry = (json["queue"] + json["next_round"]).find { |q| q["signal"] == "abaixo_do_roas_objetivo" }
      expect(entry["plan"]).to include("next" => "25", "path" => [ "25" ])
      expect(entry["steps"].join).to include("degrau só")
      expect(entry["steps"].join).not_to include("Não pule direto")

      # já com o ROAS Objetivo da campanha no alvo: não manda subir de novo; vira acompanhamento com a trava de vendas
      MlAdCampaign.where(campaign_id: 1).update_all(roas_target: 25)
      get "/api/ads/analysis", params: { account_id: account.id }, headers: auth_headers(member)
      watch = json["watch"].find { |q| q["signal"] == "abaixo_do_roas_objetivo" }
      expect(watch["action"]).to include("já está em 25", "voltar para 20")
    end

    it "variações do mesmo anúncio pai: não sugere pausar uma variação; pausar vale para o anúncio inteiro" do
      campaign(1, name: "Maquiagens")
      yesterday = Date.current - 1
      # duas variações (user products diferentes) do mesmo anúncio pai, gastando sem vender
      %w[MLB21 MLB22].each_with_index do |id, i|
        ad(id, 1, {}, title: "Base #{i}").update!(family_id: "F9", family_name: "Base Líquida", date_created: 90.days.ago)
        create(:ml_item, ml_account: account, item_id: id, user_product_id: "MLBU#{i}")
      end
      item_day("MLB21", 1, yesterday, cost: 30, amount: 10, clicks: 40, prints: 2000, units: 1)
      item_day("MLB22", 1, yesterday, cost: 8, amount: 200, clicks: 40, prints: 2000, units: 2)

      get "/api/ads/analysis", params: { account_id: account.id }, headers: auth_headers(member)

      fam = json["families"].find { |f| f["key"] == "F9" }
      expect(fam["signals"].map { |x| x["type"] }).not_to include("familia_com_multiplos_anuncios_ativos")
    end

    it "saúde com TACOS, famílias com sinais, intocáveis e a fila por dinheiro em jogo" do
      campaign(1, name: "Maquiagens")
      MlAdCampaign.where(campaign_id: 1).update_all(auction: { "7d" => { "impression_share" => 0.5, "lost_by_budget" => 0.3, "lost_by_ad_rank" => 0.2, "acos_benchmark" => 12.0, "consistent" => true } })
      yesterday = Date.current - 1
      # orgânico da conta no período
      MlAdDailyMetric.create!(ml_account_id: account.id, campaign_id: 1, date: yesterday, cost: 0, total_amount: 0, organic_amount: 1000)
      # família A: um anúncio ativo (vende) e um fora do ar com receita no período
      ad("MLB1", 1, {}, title: "Batom A ativo").update!(family_id: "F1", family_name: "Batom Vegano", date_created: 90.days.ago)
      ad("MLB2", 1, {}, title: "Batom A hold", status: "hold").update!(family_id: "F1", date_created: 90.days.ago)
      item_day("MLB1", 1, yesterday, cost: 20, amount: 300, clicks: 40, prints: 2000, units: 3)
      item_day("MLB2", 1, yesterday - 2, cost: 5, amount: 150)
      # família B: gastou e não vendeu
      ad("MLB3", 1, {}, title: "Pincel").update!(family_id: "F2", family_name: "Pincel", date_created: 90.days.ago)
      item_day("MLB3", 1, yesterday, cost: 12, amount: 0, clicks: 3, prints: 600, units: 0)
      # família C: anúncio novo (intocável)
      ad("MLB4", 1, {}, title: "Novo").update!(family_id: "F3", family_name: "Novo", date_created: 5.days.ago)
      item_day("MLB4", 1, yesterday, cost: 15, amount: 0)

      get "/api/ads/analysis", params: { account_id: account.id }, headers: auth_headers(member)

      expect(response).to have_http_status(:ok)
      h = json["health"]
      expect(h).to include("cost" => 52.0, "revenue" => 450.0, "organic" => 1000.0)
      expect(h["tacos"]).to be_within(0.01).of(52.0 / 1450 * 100)
      fam = json["families"].to_h { |f| [ f["key"], f ] }
      expect(fam["F1"]["signals"].map { |s| s["type"] }).to include("saiu_do_ar_com_historico")
      expect(fam["F2"]["signals"].map { |s| s["type"] }).to eq([ "gasto_sem_receita" ])
      expect(fam["F3"]["untouchable"]["reason"]).to include("em maturação")
      expect(json["untouchables"].map { |u| u["key"] }).to eq([ "F3" ])
      classes = json["queue"].map { |q| q["class"] }
      expect(classes.first).to eq("destravar") # receita parada vem antes do desperdício
      expect(json["queue"].first).to include("title" => "Batom Vegano", "value" => 150.0)
      expect(json["queue"].find { |q| q["class"] == "desperdicio" }).to include("title" => "Pincel", "value" => 12.0)
      expect(json["queue"].find { |q| q["class"] == "orcamento" }).to include("title" => "Campanha Maquiagens") # perde 30% por orçamento com ROAS acima da referência
      expect(json["closing"]["text"]).to include("TACOS")
    end

    it "diagnostica uma família e uma campanha, e guarda decisões com o antes e o depois" do
      campaign(1, name: "Maquiagens")
      MlAdCampaign.where(campaign_id: 1).update_all(auction: { "7d" => { "impression_share" => 0.1, "lost_by_budget" => 0.05, "lost_by_ad_rank" => 0.85, "acos_benchmark" => 12.0, "consistent" => true } }, daily_budget: 50)
      yesterday = Date.current - 1
      ad("MLB3", 1, {}, title: "Pincel").update!(family_id: "F2", family_name: "Pincel", date_created: 90.days.ago)
      item_day("MLB3", 1, yesterday, cost: 12, amount: 0, clicks: 3, prints: 600, units: 0)

      get "/api/ads/diagnosis", params: { account_id: account.id, family: "F2" }, headers: auth_headers(member)
      expect(json).to include("symptom" => "gasta_e_nao_vende")
      expect(json["avoid"]).to include("Manter o anúncio ativo esperando melhora natural.")
      expect(json["actions"].first["action"]).to include("Comparar preço")

      get "/api/ads/diagnosis", params: { account_id: account.id, campaign_id: 1 }, headers: auth_headers(member)
      expect(json).to include("symptom" => "perde_por_ad_rank")
      expect(json["avoid"].first).to include("Aumentar o orçamento")

      post "/api/ads/decisions", params: { account_id: account.id, key: "F2", signal: "gasto_sem_receita", status: "feito" }, headers: auth_headers(member)
      expect(response).to have_http_status(:forbidden)
      post "/api/ads/decisions", params: { account_id: account.id, key: "F2", signal: "gasto_sem_receita", status: "feito" }, headers: auth_headers(admin)
      expect(response).to have_http_status(:created)
      expect(json).to include("status" => "feito", "class" => "desperdicio", "title" => "Pincel")
      expect(json["before"]).to include("cost" => 12.0)

      get "/api/ads/analysis", params: { account_id: account.id }, headers: auth_headers(member)
      expect(json["decisions"].size).to eq(1)
      expect(json["history"].size).to eq(1)
      expect(json["history"].first).to include("due" => false, "days_left" => 7, "suggestions" => [])
      expect(json["history"].first["after"]).to be_nil # ainda não passou um dia fechado
      expect(json["queue"].find { |q| q["key"] == "F2" }).to be_nil # feito: sai de "O que mexer agora" e vai para o Histórico de Ações
      expect(json["routed"]).to eq("history" => 1, "ignored" => 0)

      delete "/api/ads/decisions/#{MlAdDecision.last.id}", params: { account_id: account.id }, headers: auth_headers(admin)
      expect(response).to have_http_status(:no_content)
    end

    it "Histórico de Ações: feito espera 7 dias, na revisão mostra a evolução e as sugestões; aguardar, arquivar e ignorar por 15 dias" do
      campaign(1, name: "Maquiagens")
      yesterday = Date.current - 1
      ad("MLB3", 1, {}, title: "Pincel").update!(family_id: "F2", family_name: "Pincel", date_created: 90.days.ago)
      item_day("MLB3", 1, yesterday, cost: 12, amount: 0, clicks: 3, prints: 600, units: 0)

      post "/api/ads/decisions", params: { account_id: account.id, key: "F2", signal: "gasto_sem_receita", status: "feito" }, headers: auth_headers(admin)
      decision = MlAdDecision.last
      expect(decision.review_at).to be_within(1.minute).of(7.days.from_now)

      # 8º dia: o problema persiste e aparece no card da revisão, com a evolução; a fila não repete
      decision.update!(decided_at: 8.days.ago, review_at: 1.day.ago)
      get "/api/ads/analysis", params: { account_id: account.id }, headers: auth_headers(member)
      h = json["history"].first
      expect(h).to include("due" => true, "days_left" => 0)
      expect(h["suggestions"].map { |x| x["signal"] }).to eq([ "gasto_sem_receita" ])
      expect(h["suggestions"].first).to include("persists" => true)
      expect(h["evolution"]["since"]).to include("cost" => 12.0)
      expect(json["queue"].find { |q| q["key"] == "F2" }).to be_nil

      # "Marcar como feito" na sugestão do card: fica na mesma ação, revisão em mais 7 dias
      post "/api/ads/decisions", params: { account_id: account.id, key: "F2", signal: "gasto_sem_receita", status: "feito", parent_id: decision.id }, headers: auth_headers(admin)
      expect(response).to have_http_status(:created)
      expect(MlAdDecision.count).to eq(1)
      expect(decision.reload.follow_ups.map { |f| f["type"] }).to eq([ "feito" ])
      expect(decision.review_at).to be_within(1.minute).of(7.days.from_now)

      # Aguardar mais 7 dias e arquivar (membro não pode)
      decision.update!(review_at: 1.day.ago)
      patch "/api/ads/decisions/#{decision.id}", params: { account_id: account.id, op: "aguardar" }, headers: auth_headers(member)
      expect(response).to have_http_status(:forbidden)
      patch "/api/ads/decisions/#{decision.id}", params: { account_id: account.id, op: "aguardar" }, headers: auth_headers(admin)
      expect(response).to have_http_status(:ok)
      expect(decision.reload.review_at).to be_within(1.minute).of(7.days.from_now)
      patch "/api/ads/decisions/#{decision.id}", params: { account_id: account.id, op: "arquivar" }, headers: auth_headers(admin)
      expect(decision.reload.archived_at).to be_present

      # arquivada: some do histórico e, como o problema segue, a sugestão volta para a Análise
      get "/api/ads/analysis", params: { account_id: account.id }, headers: auth_headers(member)
      expect(json["history"]).to eq([])
      expect(json["queue"].find { |q| q["key"] == "F2" }).to be_present

      # Ignorar: sai da Análise por 15 dias e volta depois, se persistir
      post "/api/ads/decisions", params: { account_id: account.id, key: "F2", signal: "gasto_sem_receita", status: "ignorado" }, headers: auth_headers(admin)
      get "/api/ads/analysis", params: { account_id: account.id }, headers: auth_headers(member)
      expect(json["queue"].find { |q| q["key"] == "F2" }).to be_nil
      expect(json["ignored"].first).to include("signal" => "gasto_sem_receita", "back_on" => (MlAdDecision.last.decided_at + 15.days).iso8601)
      expect(json["routed"]).to eq("history" => 0, "ignored" => 1)
      MlAdDecision.last.update!(decided_at: 16.days.ago)
      get "/api/ads/analysis", params: { account_id: account.id }, headers: auth_headers(member)
      expect(json["queue"].find { |q| q["key"] == "F2" }).to be_present
    end

    it "respeita o máximo de ações e manda o resto para a próxima rodada" do
      campaign(1)
      yesterday = Date.current - 1
      3.times do |i|
        ad("MLB#{i}", 1, {}, title: "P#{i}").update!(family_id: "G#{i}", family_name: "Família #{i}", date_created: 90.days.ago)
        item_day("MLB#{i}", 1, yesterday, cost: 20 + i, amount: 0, clicks: 5, prints: 600)
      end

      get "/api/ads/analysis", params: { account_id: account.id, max_actions: 2 }, headers: auth_headers(member)

      expect(json["queue"].size).to eq(2)
      expect(json["queue"].map { |q| q["value"] }).to eq([ 22.0, 21.0 ])
      expect(json["next_round"].size).to eq(1)
    end

    it "orçamento diário é o configurado no ML (budget), não o teto do dia; campanha removida fica fora do total" do
      campaign(1, name: "Novos Anúncios")
      MlAdCampaign.where(campaign_id: 1).update_all(budget: 55, daily_budget: 110)
      campaign(2, name: "11.11", status: "removed")

      get "/api/ads/analysis", params: { account_id: account.id }, headers: auth_headers(member)

      row = json["campaigns"].find { |c| c["id"] == 1 }
      expect(row).to include("daily_budget" => 55.0, "daily_cap" => 110.0)
      expect(json["structure"]["current_daily"]).to eq(55.0)
    end

    it "estrutura de campanhas: rodada coerente (dividir pelo gasto real, ROAS gradual, ativar, sem reativar pausado) e trava de 7 dias" do
      company.update!(ads_daily_budget_max: 60)
      yesterday = Date.current - 1
      # campanha compartilhada (3 famílias) perdendo por classificação; família F1 concentra o gasto com ROAS alto
      campaign(1, name: "Geral")
      MlAdCampaign.where(campaign_id: 1).update_all(roas_target: 20, auction: { "7d" => { "impression_share" => 0.3, "lost_by_budget" => 0.1, "lost_by_ad_rank" => 0.6, "consistent" => true } })
      %w[F1 F2 F3].each_with_index do |f, i|
        ad("MLB#{i + 1}", 1, {}, title: "Produto #{f}").update!(family_id: f, family_name: "Família #{f}", date_created: 90.days.ago)
      end
      # custo real da F1: margem ~31% → equilíbrio 3,21
      create(:item_metric, ml_account: account, item_id: "MLB1", sku: "SKU-1", price: 100)
      create(:ml_item, ml_account: account, item_id: "MLB1", fee_now: 16.5, ship_cost: 8.0)
      MlCost.create!(company: company, sku: "SKU-1", cost: 30, extra: 0)
      item_day("MLB1", 1, yesterday, cost: 80, amount: 1600, clicks: 200, prints: 5000, units: 20)
      item_day("MLB2", 1, yesterday, cost: 10, amount: 100, clicks: 40, prints: 1000, units: 2)
      item_day("MLB3", 1, yesterday, cost: 10, amount: 90, clicks: 40, prints: 1000, units: 2)
      # fora de campanha (idle) vendendo sozinho, com margem, custo e estoque
      ad("MLB9", nil, {}, title: "Sozinho", status: "idle")
      create(:item_metric, ml_account: account, item_id: "MLB9", sku: "SKU-9", price: 100, units_30d: 60, revenue_30d: 6000, stock: 12)
      create(:ml_item, ml_account: account, item_id: "MLB9", fee_now: 16.5, ship_cost: 8.0)
      MlCost.create!(company: company, sku: "SKU-9", cost: 30, extra: 0)
      # pausado na publicidade que rendia: a pausa é decisão do vendedor, não vira sugestão
      ad("MLB8", 1, { "cost" => 90, "total_amount" => 900, "units_quantity" => 9 }, title: "Pausado", status: "paused")
      create(:item_metric, ml_account: account, item_id: "MLB8", sku: "SKU-8", price: 100, stock: 50)
      create(:ml_item, ml_account: account, item_id: "MLB8", fee_now: 16.5, ship_cost: 8.0)
      MlCost.create!(company: company, sku: "SKU-8", cost: 30, extra: 0)

      get "/api/ads/analysis", params: { account_id: account.id }, headers: auth_headers(member)

      st = json["structure"]
      expect(st["current_daily"]).to eq(50.0)
      by_type = st["suggestions"].group_by { |x| x["type"] }
      expect(by_type.keys).to contain_exactly("dividir", "ativar")
      split = by_type.fetch("dividir").first
      # as outras famílias gastam ~R$ 2,86/dia → a Geral fica com R$ 5 e o resto vai para a exclusiva, sem dinheiro novo
      expect(split).to include("title" => "Família F1", "from_campaign" => "Geral", "daily_budget" => 45.0, "new_money" => 0.0,
                               "origin_budget_after" => 5.0, "keep_origin_roas" => 20.0)
      # ROAS Objetivo: começa 20% abaixo do praticado (20 → 16) e o piso é equilíbrio × 1,35
      expect(split).to include("roas_target" => 16.0, "roas_floor" => 4.3)
      activate = by_type.fetch("ativar").first
      # R$ 200/dia orgânicos × 3,5% = R$ 7/dia; a Geral já foi mexida nesta rodada → campanha exclusiva
      expect(activate).to include("item_ids" => [ "MLB9" ], "daily_budget" => 7, "within_limit" => true, "roas_target" => 6.4, "roas_floor" => 4.3)
      expect(activate["to_campaign"]).to include("exclusiva")
      ledger = st["plan"]["campaigns"].to_h { |c| [ c["name"], c ] }
      expect(ledger["Geral"]).to include("budget_before" => 50.0, "budget_after" => 5.0, "roas_after" => 20.0)
      expect(ledger[split["to_campaign"]]).to include("new" => true, "budget_after" => 45.0, "roas_after" => 16.0)
      expect(st["plan"]).to include("after_daily" => 57.0, "fits" => true, "reallocated_daily" => 45.0, "new_daily" => 7.0)
      expect(st["round"]).to include("cadence_days" => 7, "locked" => [])

      # Feito na divisão: a Geral (e a família) ficam travadas por 7 dias e saem da rodada
      post "/api/ads/decisions", params: { account_id: account.id, key: split["key"], signal: "estrutura_dividir", status: "feito" }, headers: auth_headers(admin)
      expect(response).to have_http_status(:created)
      expect(json).to include("status" => "feito", "class" => "estrutura", "class_label" => "Estrutura de campanhas", "title" => "Família F1")
      expect(json["action"]).to include("De Geral para nova:").and include("Orçamento +R$ 45/dia").and include("ROAS Objetivo 16.0 (piso 4.3)")
      expect(json["before"]).to include("cost" => 80.0, "campaign_ids" => [ 1 ])
      post "/api/ads/decisions", params: { account_id: account.id, key: "item:MLB9", signal: "estrutura_ativar", status: "ignorado" }, headers: auth_headers(admin)
      expect(response).to have_http_status(:created)

      get "/api/ads/analysis", params: { account_id: account.id }, headers: auth_headers(member)
      st = json["structure"]
      expect(st["round"]["locked"].map { |l| l["name"] }).to eq([ "Geral" ])
      expect(st["round"]["next_round_on"]).to eq((Time.current.in_time_zone("America/Sao_Paulo").to_date + 7).iso8601)
      expect(st["suggestions"]).to eq([]) # ignorado não trava, mas sai da Análise por 15 dias
      expect(json["ignored"].map { |d| d["signal"] }).to eq([ "estrutura_ativar" ])
      expect(json["history"].map { |d| d["signal"] }).to eq([ "estrutura_dividir" ])
    end

    it "sem limite diário o plano avisa; com teto apertado o dinheiro novo fica marcado e uma campanha abaixo do equilíbrio cede verba" do
      yesterday = Date.current - 1
      campaign(1, name: "Ruim")
      ad("MLB1", 1, {}, title: "Perde").update!(family_id: "F1", family_name: "Perde", date_created: 90.days.ago)
      create(:item_metric, ml_account: account, item_id: "MLB1", sku: "SKU-1", price: 100)
      create(:ml_item, ml_account: account, item_id: "MLB1", fee_now: 16.5, ship_cost: 8.0)
      MlCost.create!(company: company, sku: "SKU-1", cost: 60, extra: 0) # margem baixa → equilíbrio alto
      item_day("MLB1", 1, yesterday, cost: 50, amount: 60, clicks: 40, prints: 1000, units: 1)
      ad("MLB9", nil, {}, title: "Sozinho", status: "idle")
      create(:item_metric, ml_account: account, item_id: "MLB9", sku: "SKU-9", price: 100, units_30d: 60, revenue_30d: 6000, stock: 12)
      create(:ml_item, ml_account: account, item_id: "MLB9", fee_now: 16.5, ship_cost: 8.0)
      MlCost.create!(company: company, sku: "SKU-9", cost: 30, extra: 0)

      get "/api/ads/analysis", params: { account_id: account.id }, headers: auth_headers(member)
      expect(json["structure"]["plan"]["note"]).to include("Configurações")
      expect(json["structure"]["suggestions"].map { |x| x["type"] }).to eq([ "ativar" ])

      company.update!(ads_daily_budget_max: 50) # já está no teto: o anúncio novo (R$ 7/dia) só cabe com redução
      get "/api/ads/analysis", params: { account_id: account.id }, headers: auth_headers(member)
      st = json["structure"]
      activate = st["suggestions"].find { |x| x["type"] == "ativar" }
      reduce = st["suggestions"].find { |x| x["type"] == "reduzir" }
      expect(reduce).to include("from_campaign" => "Ruim", "daily_budget" => -7) # só o necessário
      expect(activate).to include("within_limit" => true)
      expect(activate["note"]).to include("redução sugerida em Ruim")
      expect(st["plan"]).to include("after_daily" => 50.0, "fits" => true)
    end
  end
end
