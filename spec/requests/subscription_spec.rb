require "rails_helper"

RSpec.describe "Assinatura e acesso", type: :request do
  let(:company) { create(:company) }
  let(:admin) { create(:user, :admin, company: company) }
  let(:plan) { Plan.create!(name: "Lunna", monthly_price: 199.9, annual_price: 1999) }

  def subscribe(**attrs)
    Subscription.create!({ company: company, plan: plan, cycle: "monthly", status: "trialing", trial_ends_at: 3.days.from_now }.merge(attrs))
  end

  it "em teste: usa o Lunna e vê quantos dias faltam" do
    subscribe

    get "/api/subscription", headers: auth_headers(admin)

    expect(json["subscription"]).to include("access" => true, "status" => "trialing", "label" => "Em teste", "trial_days_left" => 3)
    get "/api/company", headers: auth_headers(admin)
    expect(response).to have_http_status(:ok)
  end

  it "teste vencido: 402 em tudo, menos me, assinatura e sair" do
    subscribe(trial_ends_at: 1.minute.ago)
    headers = auth_headers(admin)

    get "/api/company", headers: headers
    expect(response).to have_http_status(:payment_required)
    expect(json["code"]).to eq("assinatura_inativa")

    get "/api/me", headers: headers
    expect(response).to have_http_status(:ok)
    expect(json.dig("subscription", "access")).to be(false)

    get "/api/subscription", headers: headers
    expect(response).to have_http_status(:ok)
  end

  it "pagamento em atraso mantém o acesso; cancelada e bloqueada não" do
    sub = subscribe(status: "past_due")
    get "/api/company", headers: auth_headers(admin)
    expect(response).to have_http_status(:ok)

    sub.update!(status: "canceled") # teste ainda não acabou: acesso até o fim dele
    get "/api/company", headers: auth_headers(admin)
    expect(response).to have_http_status(:ok)

    sub.update!(trial_ends_at: 1.minute.ago) # acabou: sem acesso
    get "/api/company", headers: auth_headers(admin)
    expect(response).to have_http_status(:payment_required)

    sub.update!(status: "courtesy")
    company.update!(blocked_at: Time.current)
    get "/api/me", headers: auth_headers(admin)
    expect(json["subscription"]).to include("access" => false, "blocked" => true, "label" => "Bloqueada")
  end
end
