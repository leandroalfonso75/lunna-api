require "rails_helper"

# Créditos para imagens com IA (22/12/2026): compra pelo Asaas (Pix e cartão), webhook, assinatura e teste.
RSpec.describe "/api/credits", type: :request do
  include ActiveJob::TestHelper
  let(:asaas) { "https://api-sandbox.asaas.com/v3" }
  let(:company) { create(:company, :pays_images, name: "Loja", document: "52998224725") }
  let!(:owner) { create(:user, :admin, company: company) }
  let(:member) { create(:user, company: company) }
  let(:plan) { Plan.create!(name: "Lunna", monthly_price: 199.9, annual_price: 1999, trial_days: 7) }

  before do
    company.update!(owner: owner)
    Subscription.create!(company: company, plan: plan, status: "active", cycle: "monthly", price: 199.9, provider_customer_id: "cus_1", provider_subscription_id: "sub_1")
    stub_env("ASAAS_API_KEY" => "chave-teste", "ASAAS_ENV" => nil, "ASAAS_WEBHOOK_TOKEN" => "segredo-webhook")
  end

  def webhook(id, payment)
    post "/webhooks/asaas", params: { id: id, event: "PAYMENT_RECEIVED", payment: payment }, as: :json,
                            headers: { "asaas-access-token" => "segredo-webhook" }
  end

  it "Pix: cria a cobrança e mostra o QR Code; o webhook de pago põe os créditos (uma vez); só admin compra" do
    created = stub_request(:post, "#{asaas}/payments").with { |r|
      b = JSON.parse(r.body)
      b.values_at("customer", "billingType", "value") == [ "cus_1", "PIX", 48.0 ] && b["externalReference"] == "credits:#{company.id}"
    }.to_return(body: { id: "pay_9", status: "PENDING", dueDate: "2026-12-24", invoiceUrl: "https://asaas/i/9" }.to_json)
    stub_request(:get, "#{asaas}/payments/pay_9/pixQrCode").to_return(body: { encodedImage: "iVBOR", payload: "000201pix", expirationDate: "2026-12-24 23:59:59" }.to_json)

    post "/api/credits/purchases", params: { credits: 30, billing_type: "PIX" }, headers: auth_headers(member)
    expect(response).to have_http_status(:forbidden)

    post "/api/credits/purchases", params: { credits: 30, billing_type: "PIX" }, headers: auth_headers(owner)
    expect(response).to have_http_status(:created)
    expect(created).to have_been_requested
    expect(json["purchase"]).to include("credits" => 30, "amount" => 48.0, "status" => "pendente", "pix_payload" => "000201pix", "pix_image" => "iVBOR")
    expect(json["balance"]).to eq(0)

    webhook("evt_1", { id: "pay_9", status: "RECEIVED" })
    webhook("evt_2", { id: "pay_9", status: "CONFIRMED" })
    get "/api/credits", headers: auth_headers(member)
    expect(json["balance"]).to eq(30)
    expect(json["entries"].first).to include("kind" => "entrada", "credits" => 30)
    expect(json["purchases"].first).to include("status" => "paga")
  end

  it "pacote fora da lista é recusado; cartão devolve a página de pagamento do Asaas; 'Já paguei' relê" do
    post "/api/credits/purchases", params: { credits: 7, billing_type: "PIX" }, headers: auth_headers(owner)
    expect(response).to have_http_status(:unprocessable_content)

    stub_request(:post, "#{asaas}/payments").to_return(body: { id: "pay_c", status: "PENDING", invoiceUrl: "https://asaas/i/c" }.to_json)
    post "/api/credits/purchases", params: { credits: 10, billing_type: "CREDIT_CARD" }, headers: auth_headers(owner)
    expect(json["purchase"]).to include("invoice_url" => "https://asaas/i/c", "amount" => 17.0)

    stub_request(:get, "#{asaas}/payments/pay_c").to_return(body: { id: "pay_c", status: "CONFIRMED" }.to_json)
    post "/api/credits/purchases/#{json['purchase']['id']}/refresh", headers: auth_headers(owner)
    expect(json["balance"]).to eq(10)
  end

  it "cada mês pago da assinatura mensal dá 20 créditos (uma vez por cobrança; o 1º mês 7 dias depois)" do
    webhook("evt_s1", { id: "pay_s1", subscription: "sub_1", status: "CONFIRMED", dueDate: "2026-12-15" })
    webhook("evt_s2", { id: "pay_s1", subscription: "sub_1", status: "RECEIVED", dueDate: "2026-12-15" })
    expect(Credits::Ledger.balance(company)).to eq(0)
    perform_enqueued_jobs(only: Credits::SubscriptionBonusJob)
    expect(Credits::Ledger.balance(company)).to eq(20)
    expect(company.credit_lots.first).to have_attributes(source: "assinatura")
  end

  it "Painel do Lunna: imagens sem cobrança, cortesia e regras" do
    platform = create(:user, :admin, company: company, platform_admin: true)
    patch "/api/admin/credits/companies/#{company.id}", params: { images_free: true }, headers: auth_headers(platform)
    expect(company.reload.images_free).to be(true)
    post "/api/admin/credits/companies/#{company.id}/grant", params: { credits: 15, note: "boas-vindas" }, headers: auth_headers(platform)
    expect(json["companies"].find { |c| c["id"] == company.id }).to include("balance" => 15, "images_free" => true)
    patch "/api/admin/credits", params: { monthly: 25, packages: [ { credits: 10, price: 18 } ] }, headers: auth_headers(platform), as: :json
    expect(json["settings"]).to include("monthly" => 25, "packages" => [ { "credits" => 10, "price" => 18.0 } ])
  end
end
