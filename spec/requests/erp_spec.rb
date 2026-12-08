require "rails_helper"

RSpec.describe "ERP (Configurações › ERP)", type: :request do
  let(:company) { create(:company) }
  let(:admin) { create(:user, :admin, company: company) }
  let(:member) { create(:user, company: company) }

  before { stub_env("OLIST_CLIENT_ID" => "client-olist", "OLIST_CLIENT_SECRET" => "secret-olist") }

  it "lista os ERPs: Olist disponível, Bling e UpSeller em breve" do
    get "/api/erp", headers: auth_headers(member)

    expect(response).to have_http_status(:ok)
    providers = json["providers"]
    expect(providers.map { |p| p["key"] }).to eq(%w[olist bling upseller])
    expect(providers.map { |p| p["available"] }).to eq([ true, false, false ])
    expect(providers.first["connection"]).to eq("configured" => true, "connected" => false)
    expect(providers.last["connection"]).to be_nil
  end

  it "mostra a conexão do Olist da própria empresa, sem tokens" do
    create(:olist_connection, company: company, connected_by_user: admin)
    other = create(:company)
    create(:olist_connection, company: other, status: "reauth_required")

    get "/api/erp", headers: auth_headers(member)

    olist = json["providers"].first["connection"]
    expect(olist).to include("connected" => true, "status" => "active", "connected_by" => admin.name, "products_count" => 0)
    expect(response.body).not_to include("olist-access-token", "olist-refresh-token")
  end

  it "exige login" do
    get "/api/erp"

    expect(response).to have_http_status(:unauthorized)
  end
end
