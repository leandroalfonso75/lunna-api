require "rails_helper"

RSpec.describe "Excluir conta (DELETE /api/company)", type: :request do
  let(:company) { create(:company, name: "Loja da Ana", document: "52998224725") }
  let!(:owner) { create(:user, :admin, company: company, email: "ana@loja.com") }
  let!(:other_admin) { create(:user, :admin, company: company) }
  let!(:account) { create(:ml_account, company: company) }
  let!(:other_company) { create(:company) }
  let!(:other_user) { create(:user, company: other_company) }

  before do
    company.update!(owner: owner)
    Subscription.create!(company: company, status: "trialing", cycle: "monthly", trial_ends_at: 5.days.from_now)
  end

  let(:params) { { password: "Senha@123", confirm_name: "Loja da Ana" } }

  it "o usuário principal exclui a conta e todos os dados; outras empresas não são tocadas" do
    delete "/api/company", params: params, headers: auth_headers(owner)

    expect(response).to have_http_status(:no_content)
    expect(Company.exists?(company.id)).to be(false)
    expect(User.where(company_id: company.id)).to be_empty
    expect(MlAccount.exists?(account.id)).to be(false)
    expect(Session.where(user_id: owner.id)).to be_empty
    expect(Subscription.where(company_id: company.id)).to be_empty
    expect(AccountDeletion.sole).to have_attributes(company_name: "Loja da Ana", document: "52998224725", owner_email: "ana@loja.com", users_count: 2)
    expect(Company.exists?(other_company.id)).to be(true)
    expect(User.exists?(other_user.id)).to be(true)
  end

  it "recusa sem a senha certa, com o nome diferente ou se não for o usuário principal" do
    delete "/api/company", params: params.merge(password: "Errada@123"), headers: auth_headers(owner)
    expect(json["errors"]).to eq([ "Senha incorreta." ])

    delete "/api/company", params: params.merge(confirm_name: "loja da ana"), headers: auth_headers(owner)
    expect(json["errors"]).to eq([ "O nome da empresa não confere." ])

    delete "/api/company", params: params, headers: auth_headers(other_admin)
    expect(json["errors"]).to eq([ "Só o usuário principal da conta pode excluí-la." ])

    expect(Company.exists?(company.id)).to be(true)
  end

  it "membro não pode" do
    member = create(:user, company: company)

    delete "/api/company", params: params, headers: auth_headers(member)

    expect(response).to have_http_status(:forbidden)
  end

  it "a conta da administração do Lunna não pode ser excluída por aqui" do
    owner.update!(platform_admin: true)

    delete "/api/company", params: params, headers: auth_headers(owner)

    expect(json["errors"].first).to include("administração do Lunna")
    expect(Company.exists?(company.id)).to be(true)
  end
end
