require "rails_helper"

RSpec.describe "/api/claims", type: :request do
  let(:company) { create(:company) }
  let(:member) { create(:user, company: company) }
  let(:editor) { create(:user, :editor, company: company) }
  let(:admin) { create(:user, :admin, company: company) }
  let(:account) { create(:ml_account, company: company) }

  def claim(id, **attrs)
    MlClaim.create!({ ml_account: account, claim_id: id, claim_type: "mediations", stage: "dispute", status: "opened",
                      reason_detail: "Não é da cor que escolhi", date_created: 1.day.ago, last_updated: 1.hour.ago }.merge(attrs))
  end

  it "lista as reclamações com a venda ligada (pelo pedido ou pelo envio) e o andamento da importação" do
    MlOrder.create!(order_id: 10, ml_account: account, status: "paid", date_created: 2.days.ago, total_amount: 50, shipping_id: 700,
                    buyer_nickname: "COMPRA1", buyer_name: "Maria", shipment: { "logistic_type" => "fulfillment", "destination_city" => "Recife", "destination_state" => "PE" })
    MlOrderItem.create!(order_id: 10, item_id: "MLB1", sku: "SKU-1", title: "Batom", quantity: 1, unit_price: 50, sale_fee: 5)
    claim(1, resource: "order", resource_id: 10, order_id: 10, details_synced_at: Time.current, affects_reputation: true, action_responsible: "seller")
    claim(2, resource: "shipment", resource_id: 700, status: "closed", claim_type: "cancel_purchase", date_created: 2.days.ago)
    claim(3, resource: "order", resource_id: 999, order_id: 999, date_created: 3.days.ago)
    MlClaim.create!(ml_account: create(:ml_account), claim_id: 4)

    get "/api/claims", params: { account_id: account.id }, headers: auth_headers(member)

    expect(response).to have_http_status(:ok)
    expect(json["claims"].map { |c| c["claim_id"] }).to eq([ 1, 2, 3 ])
    first = json["claims"].first
    expect(first).to include("type_label" => "Reclamação", "stage_label" => "Mediação", "status_label" => "Aberta",
                             "action_responsible_label" => "Você", "affects_reputation" => true, "detailed" => true)
    expect(first["order"]).to include("order_id" => 10, "buyer_name" => "Maria", "logistic" => "Full", "buyer_city" => "Recife/PE")
    expect(first["order"]["item"]).to include("sku" => "SKU-1")
    expect(json["claims"][1]["order"]).to include("order_id" => 10) # pelo envio
    expect(json["claims"][2]["order"]).to be_nil # venda fora do Lunna
    expect(json["import"]).to include("total" => 3, "detailed" => 1, "open" => 2)
  end

  it "busca pelo número da venda, pelo comprador e pelo motivo" do
    MlOrder.create!(order_id: 10, ml_account: account, status: "paid", date_created: 2.days.ago, shipping_id: 700, buyer_nickname: "COMPRA1")
    claim(1, resource: "shipment", resource_id: 700)
    claim(2, reason_detail: "Chegou quebrado")

    get "/api/claims", params: { account_id: account.id, q: "10" }, headers: auth_headers(member)
    expect(json["claims"].map { |c| c["claim_id"] }).to eq([ 1 ])

    get "/api/claims", params: { account_id: account.id, q: "compra1" }, headers: auth_headers(member)
    expect(json["claims"].map { |c| c["claim_id"] }).to eq([ 1 ])

    get "/api/claims", params: { account_id: account.id, q: "quebrado" }, headers: auth_headers(member)
    expect(json["claims"].map { |c| c["claim_id"] }).to eq([ 2 ])
  end

  it "detalhe com tudo o que o ML informou, mensagens sem HTML; de outra conta é 404" do
    claim(1, messages: [ { "sender_role" => "mediator", "receiver_role" => "respondent", "message" => "Olá <strong>vendedor</strong><br>tudo bem?",
                           "message_date" => "2026-11-01T11:00:00.000-03:00", "attachments" => [ { "original_filename" => "foto.jpg" } ] } ],
             expected_resolutions: [ { "expected_resolution" => "return_product", "player_role" => "complainant" } ],
             raw: { "id" => 1 }, reason: { "id" => "PDD9941" })

    get "/api/claims/1", params: { account_id: account.id }, headers: auth_headers(member)

    expect(response).to have_http_status(:ok)
    expect(json["messages"].first).to include("sender_label" => "Mercado Livre", "text" => "Olá vendedor\ntudo bem?")
    expect(json["messages"].first["attachments"].first).to include("original_filename" => "foto.jpg")
    expect(json["expected_resolutions"].first).to include("label" => "Devolver o produto")
    expect(json).to include("raw" => { "id" => 1 }, "reason_info" => { "id" => "PDD9941" })

    other = MlClaim.create!(ml_account: create(:ml_account), claim_id: 99)
    get "/api/claims/#{other.claim_id}", params: { account_id: account.id }, headers: auth_headers(member)
    expect(response).to have_http_status(:not_found)
  end

  it "devolução habilitada e efetivada: Devolvida, A caminho, Aguardando e Não devolvida" do
    now = Time.current
    ret = ->(status) { { "status" => status, "subtype" => "return_total", "shipments" => [ { "type" => "return", "status" => "x", "tracking_number" => "BR1" } ] } }
    claim(1, details_synced_at: now, devolution: ret.("delivered"), date_created: 1.day.ago)
    claim(2, details_synced_at: now, devolution: ret.("shipped"), date_created: 2.days.ago)
    claim(3, details_synced_at: now, devolution: ret.("label_generated"), date_created: 3.days.ago)
    claim(4, details_synced_at: now, devolution: ret.("expired"), date_created: 4.days.ago)
    claim(5, details_synced_at: now, actions_history: [ { "action_name" => "allow_return" } ], date_created: 5.days.ago)
    claim(8, details_synced_at: now, status: "closed", actions_history: [ { "action_name" => "allow_return" } ], date_created: 8.days.ago)
    claim(6, details_synced_at: now, date_created: 6.days.ago)
    claim(7, date_created: 7.days.ago)

    get "/api/claims", params: { account_id: account.id }, headers: auth_headers(member)

    got = json["claims"].to_h { |c| [ c["claim_id"], c["devolution_status"].slice("enabled", "label").values ] }
    expect(got).to eq(1 => [ true, "Devolvida" ], 2 => [ true, "A caminho" ], 3 => [ true, "Aguardando" ], 4 => [ true, "Não devolvida" ],
                      5 => [ true, "Aguardando" ], 6 => [ false ], 7 => [ nil ], 8 => [ true, "Não devolvida" ])
  end

  it "reembolso (integral, parcial, sem) e custo com frete na devolução" do
    now = Time.current
    pay = ->(amount, refunded) { { "payments" => [ { "status" => refunded.positive? ? "refunded" : "approved", "transaction_amount" => amount, "total_paid_amount" => amount, "transaction_amount_refunded" => refunded } ] } }
    MlOrder.create!(order_id: 10, ml_account: account, status: "cancelled", date_created: 2.days.ago, total_amount: 100, payload: pay.(100, 100))
    MlOrder.create!(order_id: 11, ml_account: account, status: "paid", date_created: 2.days.ago, total_amount: 100, payload: pay.(100, 40))
    MlOrder.create!(order_id: 12, ml_account: account, status: "paid", date_created: 2.days.ago, total_amount: 100, payload: pay.(100, 0))
    dev = { "status" => "delivered", "shipments" => [ { "type" => "return", "shipment_id" => 5 } ] }
    claim(1, order_id: 10, resource: "order", resource_id: 10, details_synced_at: now, devolution: dev, return_shipping: { "seller_cost" => 27.2 })
    claim(2, order_id: 11, resource: "order", resource_id: 11, details_synced_at: now, devolution: dev,
             return_shipping: { "seller_cost" => 27.2, "stated_cost" => 9.79 }, date_created: 2.days.ago)
    claim(3, order_id: 12, resource: "order", resource_id: 12, details_synced_at: now, status: "closed", date_created: 3.days.ago)
    # venda fora do Lunna: pelo que a reclamação diz
    claim(4, details_synced_at: now, expected_resolutions: [ { "expected_resolution" => "partial_coverage", "status" => "accepted" } ], date_created: 4.days.ago)

    get "/api/claims", params: { account_id: account.id }, headers: auth_headers(member)

    by = json["claims"].to_h { |c| [ c["claim_id"], c ] }
    expect(by[1]["refund"]).to include("key" => "integral", "label" => "Reembolso integral", "amount" => 100.0)
    expect(by[2]["refund"]).to include("key" => "parcial", "label" => "Reembolso parcial", "amount" => 40.0)
    expect(by[3]["refund"]).to include("key" => "sem", "label" => "Sem reembolso")
    expect(by[4]["refund"]).to include("key" => "parcial", "source" => "reclamacao")
    expect(by[1]["freight"]).to include("key" => "sim", "amount" => 27.2)
    expect(by[2]["freight"]).to include("key" => "sim", "amount" => 9.79, "source" => "mensagem do ML")
    expect(by[3]["freight"]).to include("key" => "nao")

    MlClaim.find_by(claim_id: 1).update!(devolution: dev.merge("status" => "expired"))
    MlClaim.find_by(claim_id: 2).update!(devolution: dev.merge("status" => "label_generated"))
    get "/api/claims", params: { account_id: account.id }, headers: auth_headers(member)
    by = json["claims"].to_h { |c| [ c["claim_id"], c ] }
    expect(by[1]["freight"]).to include("key" => "nao")
    expect(by[2]["freight"]).to include("key" => "previsto", "label" => "Sim (previsto)")
  end

  it "filtro de período (presets, mês e datas) e ordenação por coluna" do
    travel_to(Time.zone.local(2026, 11, 3, 12)) do
      now = Time.current
      claim(1, date_created: Time.zone.local(2026, 11, 2, 10), details_synced_at: now, affects_reputation: true, reason_detail: "Chegou quebrado",
               devolution: { "status" => "delivered" })
      claim(2, date_created: Time.zone.local(2026, 10, 20, 10), details_synced_at: now, affects_reputation: false, reason_detail: "Arrependimento",
               claim_type: "cancel_purchase")
      claim(3, date_created: Time.zone.local(2025, 5, 1, 10), reason_detail: "Antiga")

      get "/api/claims", params: { account_id: account.id }, headers: auth_headers(member)
      expect(json["total"]).to eq(3)
      expect(json["period"]).to include("preset" => "all")
      expect(json["months"].map { |m| m["label"] }).to eq(%w[11/2026 10/2026 05/2025])

      get "/api/claims", params: { account_id: account.id, period: "7d" }, headers: auth_headers(member)
      expect(json["claims"].map { |c| c["claim_id"] }).to eq([ 1 ])

      get "/api/claims", params: { account_id: account.id, month: "2026-10" }, headers: auth_headers(member)
      expect(json["claims"].map { |c| c["claim_id"] }).to eq([ 2 ])

      get "/api/claims", params: { account_id: account.id, from: "2025-01-01", to: "2025-12-31" }, headers: auth_headers(member)
      expect(json["claims"].map { |c| c["claim_id"] }).to eq([ 3 ])

      get "/api/claims", params: { account_id: account.id, sort: "reason", dir: "asc" }, headers: auth_headers(member)
      expect(json["claims"].map { |c| c["claim_id"] }).to eq([ 3, 2, 1 ]) # Antiga, Arrependimento, Chegou quebrado
      expect(json).to include("sort" => "reason", "dir" => "asc")

      get "/api/claims", params: { account_id: account.id, sort: "reputation", dir: "desc" }, headers: auth_headers(member)
      expect(json["claims"].map { |c| c["claim_id"] }).to eq([ 1, 2, 3 ]) # afeta, não afeta, sem detalhe no fim

      get "/api/claims", params: { account_id: account.id, sort: "return_state", dir: "asc" }, headers: auth_headers(member)
      expect(json["claims"].first["claim_id"]).to eq(1)
    end
  end

  it "detalhe com os códigos do ML em português (21/12/2026)" do
    c = claim(9, stage: "dispute", status_history: [ { "date" => 1.hour.ago.iso8601, "stage" => "dispute", "status" => "opened", "change_by" => "complainant" } ],
                 actions_history: [ { "action_name" => "generate_replace", "player_role" => "complainant", "date_created" => 1.hour.ago.iso8601 } ],
                 expected_resolutions: [ { "expected_resolution" => "change_product", "player_role" => "complainant", "status" => "accepted" } ],
                 devolution: { "status" => "label_generated", "subtype" => "return_total", "orders" => [], "shipments" => [] },
                 resolution: { "reason" => "timeout", "benefited" => [ "complainant" ], "closed_by" => "mediator" })
    get "/api/claims/#{c.claim_id}", params: { account_id: account.id }, headers: auth_headers(member)
    expect(response).to have_http_status(:ok)
    body = json["claim"] || json
    expect(body["status_history"].first["text"]).to eq("Mediação aberta pelo comprador")
    expect(body["actions_history"].first["text"]).to eq("Comprador pediu a troca do produto")
    expect(body["expected_resolutions"].first).to include("label" => "Troca do produto", "by_label" => "pelo comprador", "status_label" => "aceita")
    expect(body["devolution_summary"].first).to eq("label" => "Situação", "value" => "Etiqueta gerada: aguardando o comprador postar")
    expect(body["resolution"]).to include("reason" => "Prazo encerrado", "benefited" => [ "Comprador" ], "closed_by" => "Mercado Livre")
  end

  describe "A atender e responder" do
    let(:base) { "https://api.mercadolibre.com/post-purchase/v1/claims" }
    let(:seller_actions) { [ { "action" => "send_message_to_complainant", "due_date" => nil, "mandatory" => false }, { "action" => "refund", "mandatory" => false } ] }
    let(:players) { [ { "role" => "complainant", "type" => "buyer" }, { "role" => "respondent", "type" => "seller", "available_actions" => seller_actions } ] }

    before do
      claim(1, status: "opened", action_responsible: "seller", due_date: 2.days.from_now, players: players, details_synced_at: Time.current,
               detail: { "title" => "Responda o comprador", "description" => "Você tem até amanhã" },
               expected_resolutions: [ { "player_role" => "complainant", "expected_resolution" => "return_product" } ],
               messages: [ { "sender_role" => "complainant", "message" => "Veio errado", "message_date" => 1.hour.ago.iso8601 } ])
      claim(2, status: "opened", action_responsible: "complainant", due_date: 5.days.from_now, players: players, details_synced_at: Time.current)
      claim(3, status: "closed", action_responsible: "seller")
    end

    it "lista as que aguardam o vendedor, com prazo, ações liberadas, o que o comprador quer e a última mensagem" do
      get "/api/claims", params: { account_id: account.id, view: "atender" }, headers: auth_headers(member)

      expect(json["claims"].map { |c| c["claim_id"] }).to eq([ 1 ])
      c = json["claims"].first
      expect(c).to include("to_attend" => true, "reply_targets" => [ "complainant" ], "buyer_wants" => [ "Devolver o produto" ])
      expect(c["what_to_do"]).to include("title" => "Responda o comprador")
      expect(c["last_message"]).to include("text" => "Veio errado")
      expect(c["seller_actions"].map { |a| a["label"] }).to eq([ "Mandar mensagem ao comprador", "Reembolsar o comprador" ])
      expect(json["attention"]).to eq("to_attend" => 1, "open" => 2, "can_reply" => 2)

      get "/api/claims", params: { account_id: account.id, view: "abertas" }, headers: auth_headers(member)
      expect(json["claims"].map { |c| c["claim_id"] }).to eq([ 1, 2 ]) # a atender primeiro, depois pelo prazo
    end

    it "vale o responsável do detalhe do ML: recém-aberta sem ações ainda fica em A atender; comprador aceitou (responsável comprador) sai" do
      none = [ { "role" => "complainant", "type" => "buyer", "available_actions" => [] }, { "role" => "respondent", "type" => "seller", "available_actions" => [] } ]
      claim(4, status: "opened", action_responsible: "respondent", due_date: 1.day.from_now, players: none, details_synced_at: Time.current)
      claim(5, status: "opened", action_responsible: "complainant", due_date: 3.days.from_now, players: none, details_synced_at: Time.current)

      get "/api/claims", params: { account_id: account.id, view: "atender" }, headers: auth_headers(member)

      expect(json["claims"].map { |c| c["claim_id"] }).to contain_exactly(1, 4)
      expect(json["attention"]).to include("to_attend" => 2, "open" => 4)
      fresh = json["claims"].find { |c| c["claim_id"] == 4 }
      expect(fresh).to include("reply_targets" => [], "ml_only" => true) # o ML recusa mensagem sem a ação: responder no painel do ML
    end

    it "Já respondi no Mercado Livre: relê agora, agenda novas leituras e a reclamação sai de A atender" do
      allow(Ml::OAuth).to receive(:refresh!)
      allow(Ml::Sync::ClaimsCenter).to receive(:fetch_details).and_return({ action_responsible: "complainant" })

      expect { post "/api/claims/1/refresh", params: { account_id: account.id }, headers: auth_headers(member) }
        .to have_enqueued_job(Ml::ClaimRefreshJob).twice

      expect(response).to have_http_status(:ok)
      expect(json["to_attend"]).to be(false)
      expect(account.ml_claims.find_by(claim_id: 1).action_responsible).to eq("complainant")
    end

    it "Já respondi no Mercado Livre: sai de A atender mesmo com o ML ainda apontando o vendedor; volta com mensagem nova" do
      allow(Ml::OAuth).to receive(:refresh!)
      allow(Ml::Sync::ClaimsCenter).to receive(:fetch_details).and_return({}) # o ML continua com o vendedor como responsável
      claim = account.ml_claims.find_by(claim_id: 1)
      expect(Painel::ClaimsQuery.to_attend?(claim)).to be(true)

      post "/api/claims/1/refresh", params: { account_id: account.id }, headers: auth_headers(member)
      expect(json["to_attend"]).to be(false)
      get "/api/claims", params: { account_id: account.id, view: "atender" }, headers: auth_headers(member)
      expect(json["claims"].map { |c| c["claim_id"] }).not_to include(1)
      before_count = json["attention"]["to_attend"]
      expect(before_count).to eq(json["claims"].size) # o card conta o mesmo que a lista
      get "/api/attention", params: { account_id: account.id }, headers: auth_headers(member)
      expect(json["claims"]).to eq(before_count) # o ponto do menu também

      # mensagem nova do mediador depois do clique: volta para A atender
      claim.reload.update!(messages: [ { "sender_role" => "mediator", "date_created" => 1.minute.from_now.iso8601, "message" => "Nova" } ])
      expect(Painel::ClaimsQuery.to_attend?(claim)).to be(true)
      # mensagem do próprio vendedor não traz de volta
      claim.update!(attended_at: 2.minutes.from_now, messages: claim.messages + [ { "sender_role" => "respondent", "date_created" => 3.minutes.from_now.iso8601 } ])
      expect(Painel::ClaimsQuery.to_attend?(claim)).to be(false)
    end

    it "resolve pelo Lunna só com as ações que o ML libera, com confirmação, e registra" do
      refund = stub_request(:post, "#{base}/1/expected-resolutions/refund").to_return(status: 200, body: [ { expected_resolution: "refund" } ].to_json)
      allow(Ml::OAuth).to receive(:refresh!)
      allow(Ml::Sync::ClaimsCenter).to receive(:fetch_details).and_return({})

      get "/api/claims", params: { account_id: account.id, view: "atender" }, headers: auth_headers(member)
      expect(json["claims"].find { |c| c["claim_id"] == 1 }["resolve_actions"]).to eq([ "refund" ])

      post "/api/claims/1/resolve", params: { account_id: account.id, action_name: "refund" }, headers: auth_headers(admin)
      expect(response).to have_http_status(:unprocessable_content)

      post "/api/claims/1/resolve", params: { account_id: account.id, action_name: "refund", confirm: true }, headers: auth_headers(member)
      expect(response).to have_http_status(:forbidden)

      post "/api/claims/1/resolve", params: { account_id: account.id, action_name: "allow_return", confirm: true }, headers: auth_headers(admin)
      expect(json["errors"].first).to include("não libera")

      post "/api/claims/1/resolve", params: { account_id: account.id, action_name: "refund", confirm: true }, headers: auth_headers(admin)
      expect(response).to have_http_status(:created)
      expect(refund).to have_been_made.once
      expect(MlClaimAction.last).to have_attributes(claim_id: 1, action: "refund", status: "done", user_id: admin.id)
    end

    it "lista guardada desatualizada: relê no ML antes de agir e não chama a escrita se a ação saiu (caso #5623898366)" do
      claim = MlClaim.find_by(claim_id: 1)
      claim.update!(players: [ { "role" => "respondent", "available_actions" => [ { "action" => "allow_return" }, { "action" => "refund" } ] } ])
      allow(Ml::OAuth).to receive(:refresh!)
      fresh_players = [ { "role" => "respondent", "available_actions" => [ { "action" => "send_message_to_complainant" }, { "action" => "refund" }, { "action" => "open_dispute" } ] } ]
      allow(Ml::Sync::ClaimsCenter).to receive(:fetch_details).and_return({ players: fresh_players })
      allow_return = stub_request(:post, "#{base}/1/expected-resolutions/allow-return")

      get "/api/claims/1/actions", params: { account_id: account.id }, headers: auth_headers(admin)
      expect(json["resolve_actions"]).to eq(%w[refund open_dispute])

      claim.update!(players: [ { "role" => "respondent", "available_actions" => [ { "action" => "allow_return" } ] } ])
      post "/api/claims/1/resolve", params: { account_id: account.id, action_name: "allow_return", confirm: true }, headers: auth_headers(admin)
      expect(response).to have_http_status(:unprocessable_content)
      expect(json["errors"].first).to eq("O Mercado Livre não libera mais \"Oferecer devolução\" nesta reclamação (a lista de ações mudou; a tela foi atualizada). "                                          "Agora você pode: Mandar mensagem ao comprador, Reembolsar o comprador, Pedir mediação do Mercado Livre.")
      expect(json["claim"]["resolve_actions"]).to eq(%w[refund open_dispute])
      expect(allow_return).not_to have_been_made
      expect(MlClaimAction.count).to eq(0)
    end

    it "recusa do ML vira português com o que fazer" do
      allow(Ml::OAuth).to receive(:refresh!)
      allow(Ml::Sync::ClaimsCenter).to receive(:fetch_details).and_return({})
      stub_request(:post, "#{base}/1/expected-resolutions/refund").to_return(status: 400, body: { message: "Not valid action refund for player role respondent", error: "bad_request" }.to_json)
      post "/api/claims/1/resolve", params: { account_id: account.id, action_name: "refund", confirm: true }, headers: auth_headers(admin)
      expect(json["errors"].first).to eq("O Mercado Livre não aceitou: a ação \"Reembolsar o comprador\" não está liberada para você nesta reclamação agora. A tela foi atualizada com as ações que o Mercado Livre libera.")
      expect(MlClaimAction.last).to have_attributes(status: "failed")
    end

    it "informa o custo do frete de devolução antes de oferecer a devolução (só leitura)" do
      allow(Ml::OAuth).to receive(:refresh!)
      stub_request(:get, "#{base}/1/charges/return-cost").to_return(status: 200, body: { currency_id: "BRL", amount: 23.45 }.to_json)

      get "/api/claims/1/return_cost", params: { account_id: account.id }, headers: auth_headers(admin)

      expect(json).to eq("amount" => 23.45, "currency_id" => "BRL", "free" => false)
    end

    it "reembolso parcial manda o percentual escolhido; pedir mediação usa open-dispute" do
      MlClaim.find_by(claim_id: 1).update!(players: [ { "role" => "respondent", "available_actions" => [ { "action" => "allow_partial_refund" }, { "action" => "open_dispute" } ] } ])
      partial = stub_request(:post, "#{base}/1/expected-resolutions/partial-refund").with(body: { percentage: 30.0 }.to_json).to_return(status: 200, body: "[]")
      dispute = stub_request(:post, "#{base}/1/actions/open-dispute").to_return(status: 200, body: { id: 1, stage: "dispute" }.to_json)
      stub_request(:get, "#{base}/1/partial-refund/available-offers").to_return(status: 200, body: { available_offers: [ { amount: 13.5, percentage: 30.0 } ] }.to_json)
      allow(Ml::OAuth).to receive(:refresh!)
      allow(Ml::Sync::ClaimsCenter).to receive(:fetch_details).and_return({})

      get "/api/claims/1/partial_refund_offers", params: { account_id: account.id }, headers: auth_headers(admin)
      expect(json["available_offers"].first).to include("percentage" => 30.0)

      post "/api/claims/1/resolve", params: { account_id: account.id, action_name: "partial_refund", percentage: 30, confirm: true }, headers: auth_headers(admin)
      expect(partial).to have_been_made.once
      post "/api/claims/1/resolve", params: { account_id: account.id, action_name: "open_dispute", confirm: true }, headers: auth_headers(admin)
      expect(dispute).to have_been_made.once
      expect(MlClaimAction.pluck(:action, :status)).to eq([ %w[partial_refund done], %w[open_dispute done] ])
    end

    it "responde no Mercado Livre só com confirmação, registra e relê a reclamação" do
      send = stub_request(:post, "#{base}/1/actions/send-message").with(body: { receiver_role: "complainant", message: "Olá, vamos resolver." }.to_json)
        .to_return(status: 201, body: { id: "m1" }.to_json)
      allow(Ml::OAuth).to receive(:refresh!)
      allow(Ml::Sync::ClaimsCenter).to receive(:fetch_details).and_return({})

      post "/api/claims/1/reply", params: { account_id: account.id, receiver_role: "complainant", message: "Olá, vamos resolver." }, headers: auth_headers(admin)
      expect(response).to have_http_status(:unprocessable_content)
      expect(send).not_to have_been_made

      post "/api/claims/1/reply", params: { account_id: account.id, receiver_role: "complainant", message: "Olá, vamos resolver.", confirm: true }, headers: auth_headers(member)
      expect(response).to have_http_status(:forbidden)

      post "/api/claims/1/reply", params: { account_id: account.id, receiver_role: "complainant", message: "Olá, vamos resolver.", confirm: true }, headers: auth_headers(admin)
      expect(response).to have_http_status(:created)
      expect(send).to have_been_made.once
      expect(MlClaimReply.last).to have_attributes(claim_id: 1, receiver_role: "complainant", status: "sent", user_id: admin.id)
      expect(Ml::Sync::ClaimsCenter).to have_received(:fetch_details)
    end

    it "respondeu pelo Lunna: sai de A atender na hora, mesmo antes de o ML passar a vez ao comprador (#5619298052)" do
      stub_request(:post, "#{base}/1/actions/send-message").to_return(status: 201, body: { id: "m1" }.to_json)
      allow(Ml::OAuth).to receive(:refresh!)
      allow(Ml::Sync::ClaimsCenter).to receive(:fetch_details).and_return({}) # o ML ainda aponta o vendedor

      expect { post "/api/claims/1/reply", params: { account_id: account.id, receiver_role: "complainant", message: "Devolução com reembolso total", confirm: true }, headers: auth_headers(admin) }
        .to have_enqueued_job(Ml::ClaimRefreshJob).on_queue("claims").twice
      expect(response).to have_http_status(:created)
      claim = account.ml_claims.find_by(claim_id: 1)
      expect(Painel::ClaimsQuery.to_attend?(claim)).to be(false)
      get "/api/claims", params: { account_id: account.id, view: "atender" }, headers: auth_headers(member)
      expect(json["claims"].map { |c| c["claim_id"] }).not_to include(1)

      sent = claim.attended_at
      seller = { "sender_role" => "respondent", "date_created" => sent.iso8601, "message" => "Devolução com reembolso total" }
      # a confirmação automática do assistente do ML, segundos depois, não traz de volta
      ack = { "sender_role" => "mediator", "date_created" => (sent + 6.seconds).iso8601, "message" => "Entendido." }
      claim.update!(messages: [ seller, ack ])
      expect(Painel::ClaimsQuery.to_attend?(claim)).to be(false)
      # mensagem nova de verdade (mediador minutos depois ou comprador) traz de volta
      claim.update!(messages: [ seller, ack, { "sender_role" => "mediator", "date_created" => (sent + 5.minutes).iso8601, "message" => "Precisamos de fotos" } ])
      expect(Painel::ClaimsQuery.to_attend?(claim)).to be(true)
      claim.update!(messages: [ seller, ack, { "sender_role" => "complainant", "date_created" => (sent + 20.seconds).iso8601, "message" => "Ok" } ])
      expect(Painel::ClaimsQuery.to_attend?(claim)).to be(true)
    end

    it "recusa destinatário que o ML não libera e registra a falha quando o ML recusa" do
      allow(Ml::OAuth).to receive(:refresh!)
      post "/api/claims/1/reply", params: { account_id: account.id, receiver_role: "mediator", message: "Oi", confirm: true }, headers: auth_headers(admin)
      expect(response).to have_http_status(:unprocessable_content)
      expect(json["errors"].first).to include("mediador")
      expect(MlClaimReply.count).to eq(0)

      stub_request(:post, "#{base}/1/actions/send-message").to_return(status: 400, body: { message: "claim closed" }.to_json)
      post "/api/claims/1/reply", params: { account_id: account.id, receiver_role: "complainant", message: "Oi", confirm: true }, headers: auth_headers(admin)
      expect(response).to have_http_status(:bad_gateway)
      expect(json["errors"].first).to include("claim closed")
      expect(MlClaimReply.last).to have_attributes(status: "failed")
    end
  end

  describe "anexos (fotos do comprador e anexo na resposta)" do
    let(:base) { "https://api.mercadolibre.com/post-purchase/v1/claims" }
    let(:players) { [ { "role" => "respondent", "type" => "seller", "available_actions" => [ { "action" => "send_message_to_complainant" } ] } ] }
    let(:photo) { { "filename" => "233_abc-1.jpg", "original_filename" => "foto do defeito.jpg", "type" => "image/jpeg", "size" => 9 } }
    let(:png) { "data:image/png;base64,#{Base64.strict_encode64('PNGDATA')}" }

    before do
      allow(Ml::OAuth).to receive(:refresh!)
      claim(1, action_responsible: "seller", players: players, details_synced_at: Time.current,
               messages: [ { "sender_role" => "complainant", "message" => "Veio quebrado", "message_date" => 1.hour.ago.iso8601, "attachments" => [ photo ] } ])
      claim(2, players: [], action_responsible: "complainant")
    end

    it "mostra a foto do comprador pelo Lunna (o token do ML não sai) e só arquivos desta reclamação" do
      dl = stub_request(:get, "#{base}/1/attachments/233_abc-1.jpg/download").to_return(status: 200, body: "JPEGBYTES", headers: { "Content-Type" => "image/jpeg" })

      get "/api/claims/1", params: { account_id: account.id }, headers: auth_headers(member)
      expect(json["messages"].first["attachments"]).to eq([ photo ])

      get "/api/claims/1/attachments/233_abc-1.jpg", params: { account_id: account.id }, headers: auth_headers(member)
      expect(response).to have_http_status(:ok)
      expect(response.body).to eq("JPEGBYTES")
      expect(response.media_type).to eq("image/jpeg")
      expect(response.headers["Content-Disposition"]).to include("inline")
      expect(response.headers["Cache-Control"]).to include("private")
      expect(dl).to have_been_made.once

      get "/api/claims/1/attachments/outro.jpg", params: { account_id: account.id }, headers: auth_headers(member)
      expect(response).to have_http_status(:not_found)
      get "/api/claims/2/attachments/233_abc-1.jpg", params: { account_id: account.id }, headers: auth_headers(member)
      expect(response).to have_http_status(:not_found)
      expect(dl).to have_been_made.once
    end

    it "tipo que não é imagem nem PDF vai como download" do
      stub_request(:get, "#{base}/1/attachments/233_abc-1.jpg/download").to_return(status: 200, body: "<html>", headers: { "Content-Type" => "text/html" })
      account.ml_claims.find_by(claim_id: 1).update!(messages: [ { "attachments" => [ photo.merge("type" => "text/html") ] } ])

      get "/api/claims/1/attachments/233_abc-1.jpg", params: { account_id: account.id }, headers: auth_headers(member)
      expect(response.media_type).to eq("application/octet-stream")
      expect(response.headers["Content-Disposition"]).to include("attachment")
    end

    it "ML fora do ar: avisa sem quebrar" do
      stub_request(:get, "#{base}/1/attachments/233_abc-1.jpg/download").to_return(status: 500, body: "erro")
      get "/api/claims/1/attachments/233_abc-1.jpg", params: { account_id: account.id }, headers: auth_headers(member)
      expect(response).to have_http_status(:bad_gateway)
      expect(json["errors"].first).to include("não entregou o anexo")
    end

    it "anexo na resposta: valida, sobe ao ML e vai pelo filename junto da mensagem, com confirmação" do
      post "/api/claims/1/attachments", params: { account_id: account.id, data: "data:text/plain;base64,eA==", name: "a.txt" }, headers: auth_headers(admin), as: :json
      expect(json["errors"].first).to include("JPG, PNG ou PDF")
      post "/api/claims/2/attachments", params: { account_id: account.id, data: png, name: "x.png" }, headers: auth_headers(admin), as: :json
      expect(json["errors"].first).to include("não libera resposta")
      post "/api/claims/1/attachments", params: { account_id: account.id, data: png, name: "x.png" }, headers: auth_headers(member), as: :json
      expect(response).to have_http_status(:forbidden)

      up = stub_request(:post, "#{base}/1/attachments").with { |r| r.body.include?("PNGDATA") && r.body.include?('filename="nota_fiscal.png"') }
                                                     .to_return(status: 200, body: { user_id: 1, filename: "44739b8c.png", render_url: "https://s3/x" }.to_json)
      post "/api/claims/1/attachments", params: { account_id: account.id, data: png, name: "nota fiscal.png" }, headers: auth_headers(admin), as: :json
      expect(response).to have_http_status(:created)
      expect(json).to eq("id" => "44739b8c.png", "name" => "nota_fiscal.png", "size" => 7)
      expect(up).to have_been_made.once

      allow(Ml::Sync::ClaimsCenter).to receive(:fetch_details).and_return({})
      sent = stub_request(:post, "#{base}/1/actions/send-message")
        .with(body: { receiver_role: "complainant", message: "Segue a nota.", attachments: [ "44739b8c.png" ] }.to_json).to_return(status: 201, body: "{}")
      post "/api/claims/1/reply", params: { account_id: account.id, receiver_role: "complainant", message: "Segue a nota.", confirm: true,
                                            attachments: [ { id: "44739b8c.png", name: "nota_fiscal.png" } ] }, headers: auth_headers(admin), as: :json
      expect(response).to have_http_status(:created)
      expect(sent).to have_been_made.once
      expect(MlClaimReply.last.message).to eq("Segue a nota.\n[anexos: nota_fiscal.png]")
    end

    it "no máximo 5 anexos por resposta; recusa do ML ao subir vira português" do
      files = (1..6).map { |i| { id: "f#{i}.png", name: "f#{i}.png" } }
      post "/api/claims/1/reply", params: { account_id: account.id, receiver_role: "complainant", message: "Oi", confirm: true, attachments: files },
                                  headers: auth_headers(admin), as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(json["errors"].first).to include("No máximo 5 anexos")
      expect(MlClaimReply.count).to eq(0)

      stub_request(:post, "#{base}/1/attachments").to_return(status: 400, body: { error: "invalid_extension", message: "bad" }.to_json)
      post "/api/claims/1/attachments", params: { account_id: account.id, data: png, name: "x.png" }, headers: auth_headers(admin), as: :json
      expect(json["errors"].first).to eq("O Mercado Livre recusou o anexo: o tipo do arquivo não é aceito.")
    end
  end

  describe "assistente de contestação" do
    before do
      MlOrder.create!(order_id: 10, ml_account: account, status: "paid", date_created: 12.days.ago, total_amount: 80,
                      shipment: { "logistic_type" => "fulfillment" })
      MlOrderItem.create!(order_id: 10, item_id: "MLB1", sku: "KIT-1", title: "Secador", quantity: 1, unit_price: 80, sale_fee: 8)
      synced = { details_synced_at: Time.current, affects_reputation: true, status: "closed" }
      claim(1, **synced, order_id: 10, resource: "order", resource_id: 10, date_created: 10.days.ago, reason: { "name" => "broken_item" })
      claim(2, **synced, date_created: 55.days.ago, resolution: { "reason" => "warehouse_decision", "benefited" => [ "complainant" ] })
      claim(3, **synced, date_created: 20.days.ago, resolution: { "benefited" => [ "respondent" ] })
      claim(4, **synced, date_created: 30.days.ago, reason: { "name" => "different_than_published" })
      claim(5, **synced, date_created: 70.days.ago) # fora dos 60 dias
      claim(6, **synced, affects_reputation: false) # não afeta a reputação
    end

    it "classifica, reúne as provas e redige o texto, pelo prazo dos 60 dias" do
      get "/api/claims/contests", params: { account_id: account.id }, headers: auth_headers(member)

      expect(response).to have_http_status(:ok)
      expect(json["claims"].map { |c| [ c["claim_id"], c["group"] ] }).to eq([ [ 2, "deposito" ], [ 4, "anuncio" ], [ 3, "decisao_favor" ], [ 1, "full" ] ])
      full = json["claims"].last
      expect(full).to include("order_id" => 10, "sku" => "KIT-1", "strength" => "média", "days_left" => 49)
      expect(full["evidence"].join(" ")).to include("Secador")
      expect(full["draft"]).to include("Solicito a revisão da reclamação 1", "Full", "Agradeço a análise.")
      expect(full["contest"]).to include("status" => "pendente")
      expect(json["summary"]).to include("total" => 4, "due_7d" => 1)
    end

    it "refaz a contestação com IA lendo o caso inteiro (relato e mensagens) e usa esse texto como sugerido" do
      company.update!(openrouter_api_key: "sk-or")
      account.ml_claims.find_by(claim_id: 1).update!(messages: [
        { "sender_role" => "mediator", "date_created" => 9.days.ago.iso8601, "message" => "A compradora informou que, **no primeiro uso, a ponta derreteu**." },
        { "sender_role" => "respondent", "date_created" => 8.days.ago.iso8601, "message" => "Devolução com reembolso total" } ])
      ai = stub_request(:post, "https://openrouter.ai/api/v1/chat/completions")
        .with { |req| req.body.include?("ponta derreteu") && req.body.include?("Devolução com reembolso total") }
        .to_return(status: 200, body: { choices: [ { message: { content: {
          text: "Olá. Reclamação 1, venda #10: o relato aponta defeito de uso, resolvido no primeiro contato.",
          argument: "Resolvido no primeiro contato", attach: [ "Foto do produto devolvido" ], weak_points: [ "Sem laudo" ] }.to_json } } ] }.to_json)

      post "/api/claims/1/contest/ai", params: { account_id: account.id }, headers: auth_headers(editor)

      expect(response).to have_http_status(:ok)
      expect(ai).to have_been_requested.once
      row = json["claim"]
      expect(row["draft"]).to start_with("Olá. Reclamação 1")
      expect(row["generic_draft"]).to include("Solicito a revisão da reclamação 1") # o texto-modelo continua disponível
      expect(row["ai"]).to include("argument" => "Resolvido no primeiro contato", "attach" => [ "Foto do produto devolvido" ], "weak_points" => [ "Sem laudo" ])
      expect(account.ml_claim_contests.find_by(claim_id: 1)).to have_attributes(status: "pendente")

      # a rotina escreve as que faltam (as outras 3 pendentes) e não refaz a que já tem texto
      stub_request(:post, "https://openrouter.ai/api/v1/chat/completions")
        .to_return(status: 200, body: { choices: [ { message: { content: { text: "Olá. Outra.", argument: "x" }.to_json } } ] }.to_json)
      expect(Painel::ClaimContest.generate_missing!(account)).to eq(3)
    end

    it "usa o texto de uma contestação aceita como modelo das pendentes do mesmo motivo" do
      claim(7, details_synced_at: Time.current, affects_reputation: true, status: "closed", date_created: 5.days.ago,
               reason: { "name" => "different_than_published" }, devolution: { "status" => "delivered" })
      MlClaimContest.create!(ml_account: account, claim_id: 4, status: "aceita", contested_at: 1.hour.ago,
                             text: "Revisão da reclamação 4: argumento completo que funcionou.")

      get "/api/claims/contests", params: { account_id: account.id }, headers: auth_headers(member)

      seven = json["claims"].find { |c| c["claim_id"] == 7 }
      # peculiaridade do caso: o produto voltou (no modelo não houve devolução), então a frase é acrescentada
      expect(seven["draft"]).to eq("Revisão da reclamação 7: argumento completo que funcionou. #{Painel::ClaimContest::ADDONS[:returned]}")
      expect(seven["model"]).to include("claim_id" => 4, "same_group" => true)
      expect(seven["model"]["peculiarities"].join(" ")).to include("Devolução: no caso-modelo não houve")
      expect(seven["generic_draft"]).to include("Solicito a revisão da reclamação 7")
      expect(json["claims"].find { |c| c["claim_id"] == 1 }).not_to have_key("model") # outro motivo
    end

    it "guarda o andamento e o texto (só admin), sem enviar nada ao Mercado Livre" do
      patch "/api/claims/1/contest", params: { account_id: account.id, status: "contestada", text: "meu texto" }, headers: auth_headers(member)
      expect(response).to have_http_status(:forbidden)

      patch "/api/claims/1/contest", params: { account_id: account.id, status: "contestada", text: "meu texto" }, headers: auth_headers(admin)
      expect(response).to have_http_status(:ok)
      expect(MlClaimContest.last).to have_attributes(claim_id: 1, status: "contestada", text: "meu texto", user: admin)
      expect(MlClaimContest.last.contested_at).to be_present

      patch "/api/claims/1/contest", params: { account_id: account.id, status: "vencida" }, headers: auth_headers(admin)
      expect(response).to have_http_status(:unprocessable_content)

      get "/api/claims/contests", params: { account_id: account.id }, headers: auth_headers(member)
      expect(json["claims"].find { |c| c["claim_id"] == 1 }["contest"]).to include("status" => "contestada", "text" => "meu texto")
      expect(json["summary"]["by_status"]).to include("contestada" => 1, "pendente" => 3)
      expect(json["summary"]).to include("pending" => 3, "contested" => 1)

      # contestada fica na guia Contestadas mesmo fora dos 60 dias ou sem afetar mais a reputação
      patch "/api/claims/5/contest", params: { account_id: account.id, status: "aceita" }, headers: auth_headers(admin)
      MlClaim.find_by(claim_id: 1).update!(affects_reputation: false)
      get "/api/claims/contests", params: { account_id: account.id }, headers: auth_headers(member)
      expect(json["claims"].map { |c| c["claim_id"] }).to include(1, 5)
      expect(json["summary"]).to include("pending" => 3, "contested" => 2)
    end
  end
end
