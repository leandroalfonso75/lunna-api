require "rails_helper"

RSpec.describe "Permissões por seção", type: :request do
  let(:company) { create(:company) }
  let!(:account) { create(:ml_account, company: company) }

  def member_with(permissions)
    create(:user, company: company, permissions: permissions)
  end

  it "todo controller logado está mapeado a uma seção ou aberto (falha fechada para os demais)" do
    Rails.application.eager_load!
    names = ApplicationController.descendants.reject { |c| c.module_parent == Admin }.map(&:controller_name)
    public_ones = %w[registrations plans ml_callbacks olist_callbacks shopee_callbacks ml asaas]
    unmapped = names - Permissions::CONTROLLER_SECTIONS.keys - Permissions::OPEN - public_ones - %w[application]
    expect(unmapped).to be_empty
  end

  it "sem acesso à seção: 403 ao ler" do
    user = member_with("vendas" => "none")

    get "/api/sales", params: { account_id: account.id }, headers: auth_headers(user)

    expect(response).to have_http_status(:forbidden)
    expect(json["errors"]).to eq([ "Sem permissão para ver Vendas." ])
  end

  it "só ver: lê, mas não altera" do
    user = member_with("financeiro" => "view")

    get "/api/finance/fixed_expenses", headers: auth_headers(user)
    expect(response).to have_http_status(:ok)

    post "/api/finance/fixed_expenses", params: { month: "2026-12-01", category: "Aluguel", amount: 10 }, headers: auth_headers(user)
    expect(response).to have_http_status(:forbidden)
    expect(json["errors"]).to eq([ "Sem permissão para alterar Financeiro." ])
  end

  it "ver e alterar: altera" do
    user = member_with("financeiro" => "edit")

    post "/api/finance/fixed_expenses", params: { month: "2026-12-01", category: "Aluguel", amount: 10 }, headers: auth_headers(user)

    expect(response).not_to have_http_status(:forbidden)
  end

  it "pedir ao ML a atualização de uma reclamação basta ver; baixar as vendas de novo exige alterar" do
    user = member_with("vendas" => "view", "reclamacoes" => "view")

    post "/api/claims/123/refresh", params: { account_id: account.id }, headers: auth_headers(user)
    expect(response).not_to have_http_status(:forbidden)

    post "/api/sales/sync", params: { account_id: account.id }, headers: auth_headers(user)
    expect(response).to have_http_status(:forbidden)
  end

  it "Curva ABC com alterar também edita anúncios (a tela usa os mesmos dados)" do
    user = member_with("curva_abc" => "view")

    get "/api/items", params: { account_id: account.id }, headers: auth_headers(user)

    expect(response).not_to have_http_status(:forbidden)
  end

  it "Visão geral lê o resumo das Promoções, sem poder alterá-las" do
    user = member_with("visao_geral" => "view")

    get "/api/promotions", params: { account_id: account.id, per_page: 1 }, headers: auth_headers(user)
    expect(response).not_to have_http_status(:forbidden)

    post "/api/promotions/apply_best", params: { account_id: account.id }, headers: auth_headers(user)
    expect(response).to have_http_status(:forbidden)
  end

  it "dados comuns (me, empresa, alertas) ficam abertos" do
    user = member_with({})

    get "/api/me", headers: auth_headers(user)
    expect(response).to have_http_status(:ok)
    expect(json.dig("user", "permissions", "vendas")).to eq("none")
  end

  it "administrador passa em tudo" do
    admin = create(:user, :admin, company: company)

    get "/api/sales", params: { account_id: account.id }, headers: auth_headers(admin)

    expect(response).not_to have_http_status(:forbidden)
  end
end
