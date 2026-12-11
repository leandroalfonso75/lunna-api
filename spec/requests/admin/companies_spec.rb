require "rails_helper"

RSpec.describe "Painel do administrador do Lunna", type: :request do
  let(:lunna) { create(:company, name: "Lunna Shop") }
  let(:platform_admin) { create(:user, :admin, company: lunna, platform_admin: true) }
  let(:plan) { Plan.create!(name: "Lunna", monthly_price: 199.9, annual_price: 1999) }
  let(:client) { create(:company, name: "Loja Cliente", document: "52998224725", phone: "11987654321") }
  let!(:owner) { create(:user, :admin, company: client, name: "Dona", email: "dona@cliente.com") }

  before do
    client.update!(owner: owner)
    Subscription.create!(company: client, plan: plan, cycle: "annual", status: "trialing", price: 1999, trial_ends_at: 5.days.from_now)
  end

  it "só o administrador do Lunna entra (administrador de uma conta não)" do
    get "/api/admin/companies", headers: auth_headers(owner)
    expect(response).to have_http_status(:forbidden)

    get "/api/admin/plan", headers: auth_headers(owner)
    expect(response).to have_http_status(:forbidden)
  end

  it "lista os clientes com usuário principal e assinatura, e busca por nome, e-mail ou CPF/CNPJ" do
    get "/api/admin/companies", headers: auth_headers(platform_admin)

    row = json["companies"].find { |c| c["name"] == "Loja Cliente" }
    expect(row).to include("document" => "52998224725", "document_kind" => "cpf", "phone" => "11987654321")
    expect(row["owner"]).to include("name" => "Dona", "email" => "dona@cliente.com")
    expect(row["subscription"]).to include("status" => "trialing", "cycle" => "annual", "price" => 1999.0)
    expect(response.body).not_to include("password")

    %w[cliente dona@cliente 529.982.247-25].each do |q|
      get "/api/admin/companies", params: { q: q }, headers: auth_headers(platform_admin)
      expect(json["companies"].map { |c| c["name"] }).to eq([ "Loja Cliente" ])
    end
  end

  it "detalhe com os usuários da empresa" do
    get "/api/admin/companies/#{client.id}", headers: auth_headers(platform_admin)

    expect(json.dig("company", "users")).to contain_exactly(include("email" => "dona@cliente.com", "owner" => true))
  end

  it "bloqueia, desbloqueia, muda a assinatura e estende o teste" do
    patch "/api/admin/companies/#{client.id}", params: { blocked: true, blocked_reason: "Fraude" }, headers: auth_headers(platform_admin)
    expect(client.reload.access?).to be(false)
    expect(json.dig("company", "subscription", "blocked_reason")).to eq("Fraude")

    patch "/api/admin/companies/#{client.id}", params: { blocked: false, subscription: { status: "courtesy", notes: "Parceiro" } },
          headers: auth_headers(platform_admin)
    expect(client.reload.access?).to be(true)
    expect(client.subscription).to have_attributes(status: "courtesy", notes: "Parceiro")

    patch "/api/admin/companies/#{client.id}", params: { subscription: { status: "canceled" } }, headers: auth_headers(platform_admin)
    expect(client.subscription.reload.canceled_at).to be_present
  end

  it "define nova senha do usuário principal (regra de senha forte) e derruba as sessões dele" do
    headers = auth_headers(owner)

    post "/api/admin/companies/#{client.id}/owner_password", params: { password: "fraca" }, headers: auth_headers(platform_admin)
    expect(response).to have_http_status(:unprocessable_content)

    post "/api/admin/companies/#{client.id}/owner_password", params: { password: "NovaSenha@1" }, headers: auth_headers(platform_admin)
    expect(response).to have_http_status(:no_content)
    expect(owner.reload.authenticate("NovaSenha@1")).to be_truthy
    get "/api/me", headers: headers
    expect(response).to have_http_status(:unauthorized)
  end

  describe "excluir a conta de um cliente" do
    it "com a senha do administrador do Lunna e o nome exato: apaga tudo e registra quem excluiu" do
      delete "/api/admin/companies/#{client.id}", params: { password: "Senha@123", confirm_name: "Loja Cliente" }, headers: auth_headers(platform_admin)

      expect(response).to have_http_status(:no_content)
      expect(Company.exists?(client.id)).to be(false)
      expect(User.exists?(owner.id)).to be(false)
      expect(AccountDeletion.sole).to have_attributes(company_name: "Loja Cliente", owner_email: "dona@cliente.com",
                                                      deleted_by_email: platform_admin.email, deleted_by_platform: true)
    end

    it "recusa senha errada, nome diferente e a conta da administração do Lunna; dono de conta não usa esta rota" do
      delete "/api/admin/companies/#{client.id}", params: { password: "Errada@1", confirm_name: "Loja Cliente" }, headers: auth_headers(platform_admin)
      expect(json["errors"]).to eq([ "Senha incorreta." ])

      delete "/api/admin/companies/#{client.id}", params: { password: "Senha@123", confirm_name: "Loja" }, headers: auth_headers(platform_admin)
      expect(json["errors"]).to eq([ "O nome da empresa não confere." ])

      delete "/api/admin/companies/#{lunna.id}", params: { password: "Senha@123", confirm_name: "Lunna Shop" }, headers: auth_headers(platform_admin)
      expect(json["errors"].first).to include("administração do Lunna")

      delete "/api/admin/companies/#{client.id}", params: { password: "Senha@123", confirm_name: "Loja Cliente" }, headers: auth_headers(owner)
      expect(response).to have_http_status(:forbidden)
      expect(Company.exists?(client.id)).to be(true)
    end
  end

  it "edita os preços do plano" do
    plan
    patch "/api/admin/plan", params: { monthly_price: 149.9, annual_price: 1499, trial_days: 14 }, headers: auth_headers(platform_admin)

    expect(json["plan"]).to include("available" => true, "monthly_price" => 149.9, "annual_price" => 1499.0)
  end

  it "recusa preço abaixo de R$ 5,00 (mínimo do Asaas no cartão)" do
    plan
    patch "/api/admin/plan", params: { monthly_price: 1, annual_price: 10 }, headers: auth_headers(platform_admin)

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("R$ 5,00")
  end

  it "funciona mesmo com a assinatura da própria empresa inativa" do
    Subscription.create!(company: lunna, plan: plan, status: "canceled", cycle: "monthly")

    get "/api/admin/companies", headers: auth_headers(platform_admin)

    expect(response).to have_http_status(:ok)
  end
end
