require "rails_helper"

RSpec.describe "Cobrança pelo Asaas (cartão)", type: :request do
  let(:asaas) { "https://api-sandbox.asaas.com/v3" }
  let(:company) { create(:company, name: "Loja", document: "52998224725", phone: "11987654321") }
  let!(:owner) { create(:user, :admin, company: company) }
  let(:plan) { Plan.create!(name: "Lunna", monthly_price: 199.9, annual_price: 1999, trial_days: 7) }
  let!(:sub) { Subscription.create!(company: company, plan: plan, status: "trialing", cycle: "monthly", price: 199.9, trial_ends_at: Time.zone.parse("2026-12-15 12:00")) }
  let(:card) do
    { holder_name: "ANA", number: "4539 6560 4839 2220", expiry_month: "12", expiry_year: "30", ccv: "123",
      holder_document: "529.982.247-25", postal_code: "01310-100", address_number: "100", phone: "(11) 98765-4321" }
  end
  let(:pending) { { "id" => "pay_1", "status" => "PENDING", "dueDate" => "2026-12-15", "value" => 199.9, "creditCard" => { "creditCardNumber" => "2220", "creditCardBrand" => "VISA" } } }

  before do
    company.update!(owner: owner)
    stub_env("ASAAS_API_KEY" => "chave-teste", "ASAAS_ENV" => nil, "ASAAS_WEBHOOK_TOKEN" => "segredo-webhook")
    travel_to Time.zone.parse("2026-12-08 10:00")
  end

  def stub_remote(payments: [ pending ], status: "ACTIVE")
    stub_request(:get, "#{asaas}/subscriptions/sub_1").to_return(body: { id: "sub_1", status: status, nextDueDate: "2026-12-15" }.to_json)
    stub_request(:get, "#{asaas}/subscriptions/sub_1/payments?limit=20").to_return(body: { data: payments }.to_json)
  end

  it "cadastra o cartão: cria cliente e assinatura no Asaas com a 1ª cobrança no fim do teste, sem guardar o cartão" do
    customer = stub_request(:post, "#{asaas}/customers").with(headers: { "access_token" => "chave-teste" })
      .to_return(body: { id: "cus_1" }.to_json)
    created = stub_request(:post, "#{asaas}/subscriptions").with { |req|
      body = JSON.parse(req.body)
      body.values_at("customer", "billingType", "nextDueDate", "cycle", "value") == [ "cus_1", "CREDIT_CARD", "2026-12-15", "MONTHLY", 199.9 ] &&
        body.dig("creditCard", "number") == "4539656048392220" && body.dig("creditCard", "expiryYear") == "2030" &&
        body.dig("creditCardHolderInfo", "cpfCnpj") == "52998224725"
    }.to_return(body: { id: "sub_1", status: "ACTIVE" }.to_json)
    stub_remote

    post "/api/subscription/card", params: card, headers: auth_headers(owner)

    expect(response).to have_http_status(:ok)
    expect(customer).to have_been_requested
    expect(created).to have_been_requested
    expect(json["subscription"]).to include("status" => "trialing", "card" => { "brand" => "VISA", "last4" => "2220" }, "payment_method_registered" => true)
    expect(json["payments"].first).to include("status" => "PENDING", "due_date" => "2026-12-15")
    expect(sub.reload).to have_attributes(provider_customer_id: "cus_1", provider_subscription_id: "sub_1")
    expect(Subscription.column_names.grep(/number|ccv/)).to be_empty
  end

  it "teste já vencido: cobra hoje; com o pagamento confirmado a conta fica ativa" do
    sub.update!(trial_ends_at: 1.day.ago)
    stub_request(:post, "#{asaas}/customers").to_return(body: { id: "cus_1" }.to_json)
    stub_request(:post, "#{asaas}/subscriptions").with { |req| JSON.parse(req.body)["nextDueDate"] == "2026-12-08" }
      .to_return(body: { id: "sub_1" }.to_json)
    stub_remote(payments: [ pending.merge("status" => "CONFIRMED", "dueDate" => "2026-12-08") ])

    post "/api/subscription/card", params: card, headers: auth_headers(owner)

    expect(json["subscription"]).to include("status" => "active", "access" => true)
  end

  it "assinatura cancelada e já sem acesso volta pagando com cartão (cobra hoje e reativa)" do
    sub.update!(status: "canceled", canceled_at: 2.days.ago, trial_ends_at: 1.day.ago)
    stub_request(:post, "#{asaas}/customers").to_return(body: { id: "cus_1" }.to_json)
    stub_request(:post, "#{asaas}/subscriptions").with { |req| JSON.parse(req.body)["nextDueDate"] == "2026-12-08" }
      .to_return(body: { id: "sub_1" }.to_json)
    stub_remote(payments: [ pending.merge("status" => "CONFIRMED", "dueDate" => "2026-12-08") ])

    post "/api/subscription/card", params: card, headers: auth_headers(owner)

    expect(json["subscription"]).to include("status" => "active", "access" => true)
  end

  it "trocar o cartão de quem já tem assinatura não cria outra" do
    sub.update!(provider_customer_id: "cus_1", provider_subscription_id: "sub_1")
    update = stub_request(:put, "#{asaas}/subscriptions/sub_1/creditCard").to_return(body: { id: "sub_1" }.to_json)
    stub_remote

    post "/api/subscription/card", params: card.merge(number: "5263 8372 5327 8275"), headers: auth_headers(owner)

    expect(update).to have_been_requested
    expect(a_request(:post, "#{asaas}/subscriptions")).not_to have_been_made
    expect(json.dig("subscription", "card")).to eq("brand" => "MASTERCARD", "last4" => "8275") # o novo, não o da cobrança pendente
  end

  it "erro do Asaas aparece para o cliente; membro não cadastra cartão" do
    stub_request(:post, "#{asaas}/customers").to_return(body: { id: "cus_1" }.to_json)
    stub_request(:post, "#{asaas}/subscriptions").to_return(status: 400, body: { errors: [ { description: "Cartão inválido." } ] }.to_json)

    post "/api/subscription/card", params: card, headers: auth_headers(owner)
    expect(json["errors"]).to eq([ "Cartão inválido." ])

    post "/api/subscription/card", params: card, headers: auth_headers(create(:user, company: company))
    expect(response).to have_http_status(:forbidden)
  end

  describe "aviso do Asaas (webhook)" do
    before { sub.update!(provider_customer_id: "cus_1", provider_subscription_id: "sub_1") }

    let(:paid) { { id: "evt_1", event: "PAYMENT_CONFIRMED", payment: pending.merge("status" => "CONFIRMED", "subscription" => "sub_1") } }

    it "só aceita com o token certo" do
      post "/webhooks/asaas", params: paid, as: :json, headers: { "asaas-access-token" => "errado" }

      expect(response).to have_http_status(:unauthorized)
      expect(sub.reload.status).to eq("trialing")
    end

    it "pagamento confirmado ativa a assinatura, uma vez só por evento" do
      post "/webhooks/asaas", params: paid, as: :json, headers: { "asaas-access-token" => "segredo-webhook" }
      post "/webhooks/asaas", params: paid, as: :json, headers: { "asaas-access-token" => "segredo-webhook" }

      expect(response).to have_http_status(:ok)
      expect(sub.reload.status).to eq("active")
      expect(BillingEvent.count).to eq(1)
    end

    it "assinatura excluída no Asaas cancela no Lunna; evento de outra assinatura é ignorado sem erro" do
      post "/webhooks/asaas", params: { id: "evt_2", event: "SUBSCRIPTION_DELETED", subscription: { id: "sub_1" } }, as: :json,
           headers: { "asaas-access-token" => "segredo-webhook" }
      expect(sub.reload.status).to eq("canceled")

      post "/webhooks/asaas", params: { id: "evt_3", event: "PAYMENT_CONFIRMED", payment: { subscription: "sub_x", status: "CONFIRMED" } }, as: :json,
           headers: { "asaas-access-token" => "segredo-webhook" }
      expect(response).to have_http_status(:ok)
    end
  end

  it "excluir a conta cancela a cobrança no Asaas antes; se o Asaas falhar, não exclui" do
    sub.update!(provider_subscription_id: "sub_1")
    stub_request(:delete, "#{asaas}/subscriptions/sub_1").to_return(status: 500, body: "{}")

    delete "/api/company", params: { password: "Senha@123", confirm_name: "Loja" }, headers: auth_headers(owner)
    expect(json["errors"].first).to include("cancelar a cobrança")
    expect(Company.exists?(company.id)).to be(true)

    stub_request(:delete, "#{asaas}/subscriptions/sub_1").to_return(body: { deleted: true }.to_json)
    delete "/api/company", params: { password: "Senha@123", confirm_name: "Loja" }, headers: auth_headers(owner)
    expect(response).to have_http_status(:no_content)
  end

  describe "cancelar assinatura (cliente)" do
    it "para a cobrança no Asaas, mantém o acesso até o fim do teste e depois acaba; os dados ficam" do
      sub.update!(provider_customer_id: "cus_1", provider_subscription_id: "sub_1")
      cancel = stub_request(:delete, "#{asaas}/subscriptions/sub_1").to_return(body: { deleted: true }.to_json)

      post "/api/subscription/cancel", headers: auth_headers(owner)

      expect(cancel).to have_been_requested
      expect(json["subscription"]).to include("status" => "canceled", "access" => true, "cancelable" => false)
      expect(Time.zone.parse(json.dig("subscription", "access_until"))).to eq(sub.trial_ends_at)
      expect(sub.reload.provider_subscription_id).to be_nil

      travel_to sub.trial_ends_at + 1.minute
      expect(company.reload.access?).to be(false)
      expect(Company.exists?(company.id)).to be(true)
    end

    it "assinatura paga cancelada: acesso até o fim do período pago" do
      sub.update!(status: "active", current_period_ends_at: 20.days.from_now)

      post "/api/subscription/cancel", headers: auth_headers(owner)

      expect(json["subscription"]).to include("access" => true)
      expect(Time.zone.parse(json.dig("subscription", "access_until")).to_date).to eq(20.days.from_now.to_date)
    end

    it "membro não cancela; cortesia não tem o que cancelar" do
      post "/api/subscription/cancel", headers: auth_headers(create(:user, company: company))
      expect(response).to have_http_status(:forbidden)

      sub.update!(status: "courtesy")
      post "/api/subscription/cancel", headers: auth_headers(owner)
      expect(json["errors"]).to eq([ "Não há assinatura ativa para cancelar." ])
    end

    it "reativar depois de cancelar: a 1ª cobrança é no fim do que já estava pago" do
      sub.update!(status: "canceled", canceled_at: Time.current, current_period_ends_at: Time.zone.parse("2026-12-20 23:59"))
      stub_request(:post, "#{asaas}/customers").to_return(body: { id: "cus_1" }.to_json)
      created = stub_request(:post, "#{asaas}/subscriptions").with { |req| JSON.parse(req.body)["nextDueDate"] == "2026-12-20" }
        .to_return(body: { id: "sub_1" }.to_json)
      stub_remote

      post "/api/subscription/card", params: card, headers: auth_headers(owner)

      expect(created).to have_been_requested
      expect(json["subscription"]).to include("status" => "trialing", "access" => true)
    end
  end

  it "administrador do Lunna dando cortesia encerra a cobrança no Asaas" do
    sub.update!(provider_subscription_id: "sub_1")
    lunna_admin = create(:user, :admin, company: create(:company), platform_admin: true)
    cancel = stub_request(:delete, "#{asaas}/subscriptions/sub_1").to_return(body: { deleted: true }.to_json)

    patch "/api/admin/companies/#{company.id}", params: { subscription: { status: "courtesy" } }, headers: auth_headers(lunna_admin)

    expect(cancel).to have_been_requested
    expect(sub.reload).to have_attributes(status: "courtesy", provider_subscription_id: nil)
  end
end
