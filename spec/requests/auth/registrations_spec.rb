require "rails_helper"

RSpec.describe "Criar conta (POST /auth/sign_up e GET /auth/plan)", type: :request do
  # `rate_limit` usa o cache store do controller (config.action_controller.
  # cache_store), não Rails.cache — precisa ser limpo entre exemplos pra um
  # spec não herdar contagem de outro.
  before { ApplicationController.cache_store.clear }

  let!(:plan) { Plan.create!(name: "Lunna", monthly_price: 199.9, annual_price: 1999, trial_days: 14) }
  let(:params) do
    { company_name: "Loja da Lunna", document: "529.982.247-25", phone: "(11) 98765-4321", name: "Ana Admin",
      email: "ana@example.com", password: "Senha@123", password_confirmation: "Senha@123", cycle: "annual",
      accept_terms: "true" }
  end

  it "mostra o plano para a página de cadastro" do
    get "/auth/plan"

    expect(json["plan"]).to include("available" => true, "monthly_price" => 199.9, "annual_price" => 1999.0,
                                    "trial_days" => 14, "annual_savings" => 399.8)
  end

  it "cria empresa + usuário principal + assinatura em teste no ciclo escolhido + sessão" do
    freeze_time do
      post "/auth/sign_up", params: params

      expect(response).to have_http_status(:created)
      expect(json["token"]).to be_present
      expect(json["user"]).to include("email" => "ana@example.com", "role" => "admin")
      expect(json["user"]).not_to have_key("password_digest")
      expect(json["subscription"]).to include("access" => true, "status" => "trialing", "cycle" => "annual",
                                              "price" => 1999.0, "trial_days_left" => 14)

      company = Company.sole
      expect(company).to have_attributes(document: "52998224725", phone: "11987654321", owner: User.sole)
      expect(company.subscription).to have_attributes(trial_ends_at: 14.days.from_now, plan: plan)
    end
  end

  it "exige o aceite do contrato e da privacidade e grava o aceite (data, versões, usuário, IP) (23/12/2026)" do
    post "/auth/sign_up", params: params.except(:accept_terms)
    expect(response).to have_http_status(:unprocessable_content)
    expect(json["errors"].join).to include("aceite o Contrato de assinatura")
    expect(Company.count).to eq(0)

    freeze_time do
      post "/auth/sign_up", params: params, headers: { "User-Agent" => "Navegador de teste" }
      expect(response).to have_http_status(:created)
      expect(TermsAcceptance.sole).to have_attributes(user: User.sole, company: Company.sole, email: "ana@example.com",
                                                      terms_version: TermsAcceptance::TERMS_VERSION, privacy_version: TermsAcceptance::PRIVACY_VERSION,
                                                      accepted_at: Time.current, ip: "127.0.0.1", user_agent: "Navegador de teste")
    end
  end

  it "fechado enquanto o plano não tem preço" do
    plan.update!(monthly_price: nil)

    post "/auth/sign_up", params: params

    expect(response).to have_http_status(:unprocessable_content)
    expect(json["errors"]).to eq([ "O cadastro de novas contas ainda não está aberto." ])
    expect(Company.count).to eq(0)
  end

  it "exige CPF/CNPJ válido, telefone e não aceita o mesmo documento duas vezes" do
    post "/auth/sign_up", params: params.except(:document, :phone)
    expect(json["errors"]).to eq([ "Informe CPF ou CNPJ e telefone." ])

    post "/auth/sign_up", params: params.merge(document: "529.982.247-24")
    expect(response).to have_http_status(:unprocessable_content)

    create(:company, document: "52998224725")
    post "/auth/sign_up", params: params
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("já tem uma conta no Lunna")
  end

  it "devolve 422 pra e-mail repetido sem deixar empresa órfã" do
    create(:user, email: "ana@example.com")

    post "/auth/sign_up", params: params

    expect(response).to have_http_status(:unprocessable_content)
    expect(Company.count).to eq(1)
  end

  it "exige a confirmação da senha exatamente igual" do
    post "/auth/sign_up", params: params.merge(password_confirmation: "Senha@124")

    expect(response).to have_http_status(:unprocessable_content)
    expect(json["errors"]).to eq([ "A confirmação da senha não confere." ])
    expect(Company.count).to eq(0)
  end

  it "devolve 422 pra senha fraca" do
    post "/auth/sign_up", params: params.merge(password: "senha123", password_confirmation: "senha123")

    expect(response).to have_http_status(:unprocessable_content)
  end

  it "limita tentativas (429) depois de 5 numa hora" do
    5.times { |n| post "/auth/sign_up", params: params.merge(email: "user#{n}@example.com") }

    post "/auth/sign_up", params: params.merge(email: "outro@example.com")

    expect(response).to have_http_status(:too_many_requests)
  end
end
