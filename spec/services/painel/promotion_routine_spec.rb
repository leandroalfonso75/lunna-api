require "rails_helper"

RSpec.describe Painel::PromotionRoutine do
  let(:company) { create(:company, tax_pct: 10, fixed_expenses_pct: 5, min_margin_pct: 15) }
  let(:account) { create(:ml_account, company: company, expires_at: 3.hours.from_now) }
  let!(:item) { create(:ml_item, ml_account: account, sku: "SKU-A", price: 100, ship_cost: 10, fee_now: 10, fee_details: { "percentage_fee" => 10, "fixed_fee" => 0 }) }
  let!(:other) { create(:ml_item, ml_account: account, sku: "SKU-B", price: 100, ship_cost: 10, fee_now: 10, fee_details: { "percentage_fee" => 10, "fixed_fee" => 0 }) }
  let(:fees) { { "price" => 84, "sale_fee" => 8.4, "percentage_fee" => 10, "fixed_fee" => 0 } }

  before do
    allow(Ml::Sync::Promotions).to receive(:call)
    create(:olist_product, company: company, sku: "SKU-A", cost_price: 40, status: "A", kind: "S")
    create(:olist_product, company: company, sku: "SKU-B", cost_price: 40, status: "A", kind: "S")
    [ item, other ].each do |i|
      MlPromotionOffer.create!(ml_account: account, item_id: i.item_id, promotion_id: "C-1", promotion_type: "SELLER_CAMPAIGN", name: "C-1",
        status: "started", price: 80, original_price: 100, min_price: 50, max_price: 80, fees: fees)
      MlPromotionOffer.create!(ml_account: account, item_id: i.item_id, promotion_id: "P-2", promotion_type: "DEAL", name: "Evento",
        status: "candidate", original_price: 100, min_price: 50, max_price: 95, meli_percentage: 2, fees: fees)
    end
  end

  it "em simulação registra o antes e o depois de cada anúncio e não chama o ML" do
    run = described_class.call(account, mode: "simulation", trigger: "manual")

    expect(run).to have_attributes(status: "done", mode: "simulation")
    expect(run.totals).to include("simulado" => 2, "anuncios" => 2)
    action = run.actions.find_by(item_id: item.item_id)
    expect(action).to have_attributes(source: "simulacao", kind: "trocar", from_price: 80, to_price: 80, ok: true)
    expect(action.to_profit).to be > action.from_profit
    expect(a_request(:any, /seller-promotions/)).not_to have_been_made
  end

  it "regra própria em texto (campo antigo) não impede a rotina" do
    MlPromotionSetting.create!(ml_account: account, item_id: other.item_id, rules_note: "Nunca entrar em evento")

    run = described_class.call(account, mode: "simulation", trigger: "manual")

    expect(run.totals).to include("simulado" => 2)
    expect(run.totals).not_to have_key("regra_propria")
  end

  it "em aplicação real usa a mesma ação da tela, ligada à execução" do
    allow(Painel::PromotionActions).to receive(:apply).and_return(Painel::PromotionActions::Result.new(ok: true, message: "ok"))

    run = described_class.call(account, mode: "apply", trigger: "agendada")

    expect(run.totals).to include("aplicado" => 2)
    expect(Painel::PromotionActions).to have_received(:apply)
      .with(account, item.item_id, source: "rotina", run: run, target: { promotion_id: "P-2", promotion_type: "DEAL", action: "aderir" })
  end

  it "trava do preço não crível vale só para desconto do vendedor: campanha do ML com faixa informada é aplicada" do
    allow(Painel::PromotionActions).to receive(:apply).and_return(Painel::PromotionActions::Result.new(ok: true, message: "ok"))
    account.ml_promotion_actions.create!(item_id: item.item_id, kind: "aderir", source: "rotina", ok: false,
                                         error: "Ml::Client: 400 — Errors: ERROR_CREDIBILITY_DISCOUNTED_PRICE - The discounted price is not credible.")
    MlOrder.create!(order_id: 77, ml_account: account, status: "paid", date_created: 5.days.ago, total_amount: 45)
    MlOrderItem.create!(order_id: 77, item_id: item.item_id, sku: "SKU-A", title: "A", quantity: 1, unit_price: 45, sale_fee: 4)

    run = described_class.call(account, mode: "apply", trigger: "agendada")

    expect(run.actions.where(item_id: item.item_id, kind: "revisar")).to be_empty
    expect(Painel::PromotionActions).to have_received(:apply)
      .with(account, item.item_id, source: "rotina", run: run, target: { promotion_id: "P-2", promotion_type: "DEAL", action: "aderir" })
  end

  context "caso real (02/12/2026): desconto próprio travado e a campanha 12.12 começando amanhã" do
    let!(:stick) do
      create(:ml_item, ml_account: account, sku: "SKU-S", price: 49.70, ship_cost: 0, fee_now: 6.5, fee_details: { "percentage_fee" => 13, "fixed_fee" => 0 })
    end
    let(:stick_fees) { { "price" => 39.04, "sale_fee" => 5.08, "percentage_fee" => 13, "fixed_fee" => 0 } }

    before do
      company.update!(min_margin_pct: 25, max_margin_pct: 30)
      create(:olist_product, company: company, sku: "SKU-S", cost_price: 18.35, status: "A", kind: "S") # 25% de margem a R$ 39,04
      MlPromotionOffer.create!(ml_account: account, item_id: stick.item_id, promotion_id: nil, promotion_type: "PRICE_DISCOUNT", name: "Desconto próprio",
                               status: "candidate", original_price: 49.70, min_price: 10, max_price: 47.21, fees: stick_fees)
      MlPromotionOffer.create!(ml_account: account, item_id: stick.item_id, promotion_id: "P-1212", promotion_type: "DEAL", name: "12.12",
                               status: "candidate", original_price: 49.70, min_price: 11.88, max_price: 47.21, fees: stick_fees,
                               start_date: 1.day.from_now.beginning_of_day, finish_date: 11.days.from_now)
      # a Black Friday deixou o anúncio a R$ 34,27 e o ML recusou o desconto acima disso (preço não crível)
      account.ml_promotion_actions.create!(item_id: stick.item_id, kind: "trocar", source: "rotina", ok: true, from_price: 34.27, created_at: 2.days.ago)
      account.ml_promotion_actions.create!(item_id: stick.item_id, kind: "aderir", source: "rotina", ok: false, to_type: "PRICE_DISCOUNT",
                                           error: "Ml::Client: 400 — Errors: ERROR_CREDIBILITY_DISCOUNTED_PRICE - The discounted price is not credible.")
    end

    it "programa a 12.12 dentro da faixa do ML e das regras, em vez de mandar para revisar" do
      calls = []
      allow(Painel::PromotionActions).to receive(:apply) do |acc, item_id, source:, run:, target:|
        calls << [ item_id, target ]
        rec = acc.ml_promotion_actions.create!(item_id: item_id, kind: "aderir", source: source, run: run, ok: true, to_type: target[:promotion_type],
                                               to_promotion_id: target[:promotion_id])
        Painel::PromotionActions::Result.new(ok: true, message: "ok", action: rec)
      end

      run = described_class.call(account, mode: "apply", trigger: "agendada")

      call = calls.find { |id, _| id == stick.item_id }
      expect(call&.last).to include(promotion_id: "P-1212", promotion_type: "DEAL", action: "aderir")
      done = run.actions.where(item_id: stick.item_id).order(:id).last
      expect(done.error).to include("12.12 programada para começar em", "no lugar da oferta travada", "preço não crível")
      margin = done.error[/margem ([\d,]+)%/, 1].tr(",", ".").to_f
      expect(margin).to be >= 25
      expect(run.actions.where(item_id: stick.item_id, kind: "revisar")).to be_empty
    end

    it "sem campanha do ML que caiba, continua em revisar com o motivo" do
      MlPromotionOffer.where(item_id: stick.item_id, promotion_type: "DEAL").delete_all
      allow(Painel::PromotionActions).to receive(:apply).and_return(Painel::PromotionActions::Result.new(ok: true, message: "ok"))

      run = described_class.call(account, mode: "apply", trigger: "agendada")

      expect(run.actions.find_by(item_id: stick.item_id)).to have_attributes(kind: "revisar", error: a_string_including("menor preço praticado nos últimos 30 dias", "R$ 34,27"))
    end
  end

  it "rodada que ficou em andamento por um reinício é marcada como interrompida" do
    old = account.ml_promotion_runs.create!(mode: "apply", trigger: "agendada", started_at: 3.hours.ago)
    recent = account.ml_promotion_runs.create!(mode: "apply", trigger: "agendada", started_at: 10.minutes.ago)
    allow(Painel::PromotionActions).to receive(:apply).and_return(Painel::PromotionActions::Result.new(ok: true, message: "ok"))

    described_class.call(account, mode: "simulation", trigger: "manual")

    expect(old.reload).to have_attributes(status: "interrompida", error: a_string_including("reiniciou"))
    expect(old.finished_at).to be_present
    expect(recent.reload.status).to eq("running")
  end

  it "o job de cada hora só roda para empresas com a rotina ligada, no horário e no dia escolhidos, no modo escolhido" do
    allow(described_class).to receive(:call)
    now = Time.find_zone("America/Sao_Paulo").parse("2026-11-03 14:00") # segunda-feira
    travel_to(now) do
      Ml::PromotionsRoutineJob.perform_now
      expect(described_class).not_to have_received(:call)

      company.update!(promo_routine_enabled: true, promo_routine_mode: "apply", promo_schedule_hour: 14, promo_schedule_days: [ 1, 2, 3, 4, 5 ])
      Ml::PromotionsRoutineJob.perform_now
      expect(described_class).to have_received(:call).with(account, mode: "apply", trigger: "agendada").once

      company.update!(promo_schedule_hour: 15)
      Ml::PromotionsRoutineJob.perform_now
      expect(described_class).to have_received(:call).once # outra hora: não roda
    end
    travel_to(now + 6.days) { Ml::PromotionsRoutineJob.perform_now } # domingo, fora dos dias
    expect(described_class).to have_received(:call).once
  end

  it "se a execução do dia não aconteceu na hora marcada (conta sem autorização), roda na próxima hora do mesmo dia" do
    company.update!(promo_routine_enabled: true, promo_routine_mode: "apply", promo_schedule_hour: 1, promo_schedule_days: [ 0, 1, 2, 3, 4, 5, 6 ])
    zone = Time.find_zone("America/Sao_Paulo")
    calls = []
    allow(described_class).to receive(:call) do |acc, **opts|
      calls << opts
      acc.ml_promotion_runs.create!(mode: opts[:mode], trigger: "agendada", status: "done", started_at: Time.current)
    end

    account.update!(status: "reauth_required")
    travel_to(zone.parse("2026-11-28 01:00")) { Ml::PromotionsRoutineJob.perform_now }
    expect(calls).to be_empty # conta sem autorização: não roda

    account.update!(status: "active")
    travel_to(zone.parse("2026-11-28 00:00")) { Ml::PromotionsRoutineJob.perform_now }
    expect(calls).to be_empty # antes da hora marcada
    travel_to(zone.parse("2026-11-28 15:00")) { Ml::PromotionsRoutineJob.perform_now }
    expect(calls).to eq([ { mode: "apply", trigger: "agendada" } ]) # recuperou a execução perdida
    travel_to(zone.parse("2026-11-28 16:00")) { Ml::PromotionsRoutineJob.perform_now }
    expect(calls.size).to eq(1) # já rodou hoje
    travel_to(zone.parse("2026-11-29 01:00")) { Ml::PromotionsRoutineJob.perform_now }
    expect(calls.size).to eq(2) # dia seguinte, na hora marcada
  end

  it "execução que falhou é tentada de novo na hora seguinte, até 3 vezes no dia" do
    company.update!(promo_routine_enabled: true, promo_routine_mode: "apply", promo_schedule_hour: 1, promo_schedule_days: [ 0, 1, 2, 3, 4, 5, 6 ])
    zone = Time.find_zone("America/Sao_Paulo")
    allow(described_class).to receive(:call) { |acc, **| acc.ml_promotion_runs.create!(mode: "apply", trigger: "agendada", status: "failed", started_at: Time.current) }

    (1..6).each { |h| travel_to(zone.parse("2026-11-28 #{format('%02d', h)}:00")) { Ml::PromotionsRoutineJob.perform_now } }
    expect(described_class).to have_received(:call).exactly(3).times
  end

  describe "verificação de hora em hora (só anúncio que ficou sem promoção)" do
    before do
      account.update!(promotions_synced_at: 10.minutes.ago)
      company.update!(max_margin_pct: 20) # preço cheio (25%) acima da máxima: a promoção entra (como no Gloss de 28/11)
      MlPromotionOffer.where(item_id: item.item_id, promotion_id: "C-1").delete_all # o item perdeu a promoção
      allow(Painel::PromotionActions).to receive(:apply).and_return(Painel::PromotionActions::Result.new(ok: true, message: "ok"))
    end

    it "coloca na melhor oferta só o anúncio sem promoção; não mexe em quem tem promoção e registra só o que aplicou" do
      run = described_class.lost_check(account)

      expect(Painel::PromotionActions).to have_received(:apply).once
      expect(Painel::PromotionActions).to have_received(:apply)
        .with(account, item.item_id, source: "rotina", run: run, target: { promotion_id: "P-2", promotion_type: "DEAL", action: "aderir" })
      expect(run).to have_attributes(trigger: "sem_promocao_hora", mode: "apply", status: "done")
      expect(run.totals).to include("aplicado" => 1)
    end

    it "respeita \"não automatizar\" e não deixa execução nem registro quando não há o que fazer" do
      MlPromotionSetting.create!(ml_account: account, item_id: item.item_id, automation_enabled: false)

      expect { expect(described_class.lost_check(account)).to be_nil }.not_to change(MlPromotionRun, :count)
      expect(Painel::PromotionActions).not_to have_received(:apply)
      expect(MlPromotionAction.count).to eq(0)
    end

    it "não entra com prejuízo (limite por valor abaixo do custo)" do
      OlistProduct.where(sku: "SKU-A").update_all(cost_price: 95)
      MlPromotionSetting.create!(ml_account: account, item_id: item.item_id, limit_mode: "price", min_price: 50, max_price: 95)

      expect(described_class.lost_check(account)).to be_nil
      expect(Painel::PromotionActions).not_to have_received(:apply)
    end

    it "não age com promoções velhas (sincronização parada) nem em anúncio mexido há pouco" do
      account.update!(promotions_synced_at: 3.hours.ago)
      expect(described_class.lost_check(account)).to be_nil

      account.update!(promotions_synced_at: 5.minutes.ago)
      account.ml_promotion_actions.create!(item_id: item.item_id, kind: "aderir", source: "rotina", ok: false, error: "No candidates found")
      expect(described_class.lost_check(account)).to be_nil
      expect(Painel::PromotionActions).not_to have_received(:apply)
    end

    it "o job roda a verificação nas outras horas só com a rotina em aplicação real" do
      allow(described_class).to receive(:lost_check)
      zone = Time.find_zone("America/Sao_Paulo")
      company.update!(promo_routine_enabled: true, promo_routine_mode: "simulation", promo_schedule_hour: 1, promo_schedule_days: [ 0, 1, 2, 3, 4, 5, 6 ])
      account.ml_promotion_runs.create!(mode: "simulation", trigger: "agendada", status: "done", started_at: zone.parse("2026-11-28 01:00"))
      travel_to(zone.parse("2026-11-28 10:00")) { Ml::PromotionsRoutineJob.perform_now }
      expect(described_class).not_to have_received(:lost_check)

      company.update!(promo_routine_mode: "apply")
      travel_to(zone.parse("2026-11-28 10:00")) { Ml::PromotionsRoutineJob.perform_now }
      expect(described_class).to have_received(:lost_check).with(account).once
    end
  end

  it "horário, dias, base da margem e alvo têm validação" do
    expect(company.update(promo_schedule_hour: 24)).to be false
    expect(company.update(promo_schedule_days: [ 7 ])).to be false
    expect(company.update(promo_margin_basis: "x")).to be false
    expect(company.update(promo_schedule_hour: 0, promo_schedule_days: [], promo_margin_basis: "before_ads", promo_price_target: "max")).to be true
  end

  it "anúncio marcado para não automatizar não é mexido, mas a melhor oferta fica registrada como sugestão" do
    MlPromotionSetting.create!(ml_account: account, item_id: other.item_id, automation_enabled: false)

    run = described_class.call(account, mode: "simulation", trigger: "manual")

    expect(run.totals).to include("simulado" => 1, "automacao_desligada" => 1)
    skipped = run.actions.find_by(item_id: other.item_id)
    expect(skipped).to have_attributes(kind: "pular", error: a_string_including("não automatizar"))
    expect(skipped.to_price).to be_present
  end

  it "não mexe em anúncio que já tem promoção programada para começar depois" do
    MlPromotionOffer.where(item_id: item.item_id, promotion_id: "P-2").update_all(status: "pending", price: 80, start_date: 10.days.from_now)

    run = described_class.call(account, mode: "simulation", trigger: "manual")

    expect(run.actions.find_by(item_id: item.item_id)).to have_attributes(kind: "pular", error: a_string_including("programada"))
  end

  it "oferta cabível que só aumentaria o preço fica programada para o fim da promoção atual (Em vigor x Programada)" do
    include ActiveJob::TestHelper
    finish = 3.days.from_now.change(sec: 0)
    MlPromotionOffer.where(item_id: item.item_id).delete_all
    # hoje: desconto próprio a R$ 70 (margem abaixo da mínima de 15%); a cabível é o desconto próprio mais caro. A máxima
    # de 24% tira o preço cheio (25%) dos limites: sem ela, o anúncio só voltaria ao preço cheio quando a atual acabasse
    MlPromotionSetting.create!(ml_account: account, item_id: item.item_id, min_margin_pct: 15, max_margin_pct: 24)
    MlPromotionOffer.create!(ml_account: account, item_id: item.item_id, promotion_id: nil, promotion_type: "PRICE_DISCOUNT",
      status: "started", price: 70, original_price: 100, min_price: 20, max_price: 95, fees: fees, start_date: 2.days.ago, finish_date: finish)
    allow(Painel::PromotionActions).to receive(:apply).and_return(Painel::PromotionActions::Result.new(ok: true, message: "ok"))

    run = nil
    expect { run = described_class.call(account, mode: "apply", trigger: "agendada") }
      .to have_enqueued_job(Ml::PromotionsApplyJob)
      .with(account.id, [ item.item_id ], nil, { "promotion_id" => "", "promotion_type" => "PRICE_DISCOUNT", "force" => true })
      .at(finish + 5.minutes)

    action = run.actions.find_by(item_id: item.item_id)
    expect(action).to have_attributes(kind: "agendar", ok: true, from_price: 70, from_type: "PRICE_DISCOUNT", to_type: "PRICE_DISCOUNT")
    expect(action.to_price).to be > 70
    expect(action.effective_at).to be_within(1.second).of(finish + 5.minutes)
    expect(action.from_finish).to be_within(1.second).of(finish)
    expect(action.error).to include("programada para quando a promoção atual acabar")

    row = Painel::PromotionRunReport.detail(account, run.id)[:rows].find { |r| r[:item_id] == item.item_id }
    expect(row[:effect]).to include(key: "programada", label: "Programada")
    expect(Painel::PromotionRunReport.detail(account, run.id)[:highlights])
      .to include(a_string_including("anúncios avaliados"), a_string_including("ficou programado"), "Nenhuma recusa do Mercado Livre.")
    expect(row[:before][:finish]).to be_within(1.second).of(finish)
    sim = described_class.call(account, mode: "simulation", trigger: "manual")
    other_row = Painel::PromotionRunReport.detail(account, sim.id)[:rows].find { |r| r[:item_id] == other.item_id }
    expect(other_row[:effect]).to include(key: "em_vigor", label: "Em vigor") # troca na hora

    # a rodada seguinte não programa de novo
    expect { described_class.call(account, mode: "apply", trigger: "agendada") }.not_to have_enqueued_job(Ml::PromotionsApplyJob)

    # na tela: sai de "Para revisar" e vai para "Programado", com a troca marcada (pedido do usuário em 15/11/2026)
    list = Painel::PromotionsQuery.call(account, {})
    row = list[:items].flat_map { |r| r[:group] ? r[:children] : [ r ] }.find { |r| r[:item_id] == item.item_id }
    expect(row[:status]).to include(key: "programado", label: "Programado")
    expect(row[:scheduled]).to include(type: "PRICE_DISCOUNT", effective_at: be_within(1.second).of(finish + 5.minutes))
    expect(list[:counts]).to include("programado" => 1, "para_revisar" => 0)
    expect(list[:summary]).to include(scheduled: 1, to_review: 0)
  end

  describe "mínima inalcançável (15/11/2026)" do
    # preço cheio R$ 100: 100 − 10 tarifa − 10 imposto − 5 desp. oper. − 10 frete − 40 custo = 25% de margem; mínima 30%
    before do
      MlPromotionOffer.where(item_id: item.item_id, promotion_type: "SELLER_CAMPAIGN").delete_all
      MlPromotionSetting.create!(ml_account: account, item_id: item.item_id, min_margin_pct: 30, max_margin_pct: 40)
    end

    it "sai de Para revisar e a rotina deixa na oferta de maior margem (a mais perto da mínima)" do
      list = Painel::PromotionsQuery.call(account, {})
      row = list[:items].flat_map { |r| r[:group] ? r[:children] : [ r ] }.find { |r| r[:item_id] == item.item_id }
      expect(row[:status]).to include(key: "minima_inalcancavel", label: "Mínima inalcançável")
      expect(row[:unreachable]).to include(min_pct: 30.0, full_price_margin: 25.0, loss: false)
      expect(row[:unreachable][:closest]).to include(type: "DEAL", price: 95.0)
      expect(list[:summary]).to include(unreachable: 1, to_review: 0)

      allow(Painel::PromotionActions).to receive(:apply).and_return(Painel::PromotionActions::Result.new(ok: true, message: "ok"))
      run = described_class.call(account, mode: "apply", trigger: "agendada")
      expect(Painel::PromotionActions).to have_received(:apply)
        .with(account, item.item_id, source: "rotina", run: run, target: hash_including(promotion_id: "P-2", promotion_type: "DEAL", price: 95.0, force: true))
    end

    it "prejuízo em qualquer oferta: fica como está, sem ir para revisar" do
      OlistProduct.find_by(sku: "SKU-A").update!(cost_price: 200)
      allow(Painel::PromotionActions).to receive(:apply).and_return(Painel::PromotionActions::Result.new(ok: true, message: "ok"))
      run = described_class.call(account, mode: "apply", trigger: "agendada")

      expect(Painel::PromotionActions).not_to have_received(:apply).with(account, item.item_id, anything)
      expect(run.actions.find_by(item_id: item.item_id)).to have_attributes(kind: "pular", error: a_string_including("prejuízo em qualquer oferta"))
      expect(run.totals).to include("inalcancavel" => 1)
      expect(run.totals["revisar"].to_i).to eq(0)
    end
  end

  it "simulação não conta como programada: a rodada real programa a cabível mesmo depois de uma simulação" do
    include ActiveJob::TestHelper
    finish = 3.days.from_now.change(sec: 0)
    MlPromotionOffer.where(item_id: item.item_id).delete_all
    MlPromotionSetting.create!(ml_account: account, item_id: item.item_id, min_margin_pct: 15, max_margin_pct: 24) # preço cheio fora
    MlPromotionOffer.create!(ml_account: account, item_id: item.item_id, promotion_id: nil, promotion_type: "PRICE_DISCOUNT",
      status: "started", price: 70, original_price: 100, min_price: 20, max_price: 95, fees: fees, start_date: 2.days.ago, finish_date: finish)
    allow(Painel::PromotionActions).to receive(:apply).and_return(Painel::PromotionActions::Result.new(ok: true, message: "ok"))

    described_class.call(account, mode: "simulation", trigger: "manual")
    expect { described_class.call(account, mode: "apply", trigger: "agendada") }
      .to have_enqueued_job(Ml::PromotionsApplyJob).with(account.id, [ item.item_id ], nil, anything)
  end

  it "um anúncio que dá erro na avaliação fica de fora com o motivo, e a rotina segue com os demais" do
    real = Painel::PromotionsQuery.instance_method(:build_row)
    allow_any_instance_of(Painel::PromotionsQuery).to receive(:build_row) do |query, it, *rest|
      raise TypeError, "can't convert nil into Float" if it.item_id == item.item_id

      real.bind_call(query, it, *rest)
    end

    run = described_class.call(account, mode: "simulation", trigger: "manual")

    expect(run.status).to eq("done")
    expect(run.totals["erro"]).to eq(1)
    expect(run.actions.find_by(item_id: item.item_id).error).to include("não avaliado", "can't convert nil into Float")
  end
end
