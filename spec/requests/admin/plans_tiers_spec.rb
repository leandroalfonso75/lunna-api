require "rails_helper"

# Painel do Lunna: os 3 planos, fundador e implantação (23/12/2026).
RSpec.describe "Painel do Lunna: planos", type: :request do
  let(:asaas) { "https://api-sandbox.asaas.com/v3" }
  let(:company) { create(:company, document: "52998224725") }
  let(:admin) { create(:user, :admin, company: create(:company), platform_admin: true) }
  let!(:inicio) { Plan.create!(name: "Início", key: "inicio", position: 1, monthly_price: 147, annual_price: 1470, founder_annual_price: 1176, trial_days: 15, sales_limit: 500, text_limit: 150, implementation_fee: 497) }
  let!(:cresc) { Plan.create!(name: "Crescimento", key: "crescimento", position: 2, monthly_price: 297, annual_price: 2970, founder_annual_price: 2376, trial_days: 15, sales_limit: 2500, text_limit: 500, implementation_fee: 497) }
  let!(:sub) { Subscription.create!(company: company, plan: inicio, status: "active", cycle: "monthly", price: 147, provider_customer_id: "cus_1") }

  before { stub_env("ASAAS_API_KEY" => "chave-teste", "ASAAS_ENV" => nil) }

  it "lista e edita os planos" do
    get "/api/admin/plans", headers: auth_headers(admin)
    expect(json["plans"].map { |p| p["key"] }).to eq(%w[inicio crescimento])
    patch "/api/admin/plans/#{cresc.id}", params: { text_limit: 600 }, headers: auth_headers(admin)
    expect(cresc.reload.text_limit).to eq(600)
  end

  it "troca o plano, aplica o preço de fundador (anual, 12 meses) e tira" do
    patch "/api/admin/companies/#{company.id}", params: { subscription: { plan_id: cresc.id, founder: true } }, headers: auth_headers(admin)
    expect(sub.reload).to have_attributes(plan: cresc, cycle: "annual", price: 2376)
    expect(sub.founder_until).to be_within(1.day).of(12.months.from_now)
    patch "/api/admin/companies/#{company.id}", params: { subscription: { founder: false } }, headers: auth_headers(admin)
    expect(sub.reload).to have_attributes(price: 2970, founder_until: nil)
  end

  it "cobra a implantação à parte no mensal (link do Asaas)" do
    created = stub_request(:post, "#{asaas}/payments").with { |r| JSON.parse(r.body).values_at("billingType", "value") == [ "UNDEFINED", 497.0 ] }
      .to_return(body: { id: "pay_impl", status: "PENDING", invoiceUrl: "https://asaas/i/impl" }.to_json)
    post "/api/admin/companies/#{company.id}/implementation", headers: auth_headers(admin)
    expect(created).to have_been_requested
    expect(json.dig("company", "subscription", "implementation")).to include("url" => "https://asaas/i/impl")
    post "/api/admin/companies/#{company.id}/implementation", headers: auth_headers(admin)
    expect(response).to have_http_status(:unprocessable_content)
  end
end
