require "rails_helper"

# Conector Shopee (17/12/2026). A Shopee é simulada (Faraday de teste): nada sai daqui.
RSpec.describe "Shopee", type: :request do
  include ActiveJob::TestHelper

  let(:company) { create(:company) }
  let(:admin) { create(:user, :admin, company: company) }
  let(:member) { create(:user, company: company) }
  let(:stubs) { Faraday::Adapter::Test::Stubs.new }
  let(:http) { Faraday.new(url: "https://partner.test-stable.shopeemobile.com") { |f| f.options.params_encoder = Faraday::FlatParamsEncoder; f.adapter :test, stubs } }
  let(:creds) { { partner_id: 2001234, partner_key: "chave-de-teste", env: "sandbox" } }

  before do
    PlatformSetting.current.update!(shopee_partner_id: "2001234", shopee_partner_key: "chave-de-teste", shopee_env: "sandbox")
    allow(Shopee::Client).to receive(:new).and_wrap_original { |m, **kw| m.call(**{ credentials: creds, http: http, clock: -> { 1_700_000_000 } }.merge(kw)) }
  end

  it "assina como a Shopee pede (HMAC-SHA256 de partner_id + caminho + timestamp [+ token + loja])" do
    client = Shopee::Client.new
    url = client.authorize_url("https://api.exemplo/auth/shopee/callback?state=abc")
    expected = OpenSSL::HMAC.hexdigest("SHA256", "chave-de-teste", "2001234/api/v2/shop/auth_partner1700000000")
    expect(url).to start_with("https://partner.test-stable.shopeemobile.com/api/v2/shop/auth_partner?")
    expect(Rack::Utils.parse_query(URI(url).query)).to include("partner_id" => "2001234", "timestamp" => "1700000000", "sign" => expected,
                                                                "redirect" => "https://api.exemplo/auth/shopee/callback?state=abc")
  end

  it "conecta a loja pelo fluxo do Lunna: link, callback, conexão e anúncios lidos" do
    post "/api/shopee_shops/authorize", headers: auth_headers(member)
    expect(response).to have_http_status(:forbidden)

    post "/api/shopee_shops/authorize", headers: auth_headers(admin)
    state = Rack::Utils.parse_query(URI(Rack::Utils.parse_query(URI(json["url"]).query)["redirect"]).query)["state"]
    expect(ShopeeOauthState.find_by(state: state)).to be_present

    get "/auth/shopee/callback", params: { code: "c0de", shop_id: "777", state: state }
    expect(response.location).to include("/configuracoes?aba=contas&shopee_code=c0de&shop_id=777&state=#{state}")

    stubs.post("/api/v2/auth/token/get") { [ 200, {}, { access_token: "tok", refresh_token: "ref", expire_in: 14_400 }.to_json ] }
    stubs.get("/api/v2/shop/get_shop_info") { [ 200, {}, { shop_name: "Loja Teste", region: "BR" }.to_json ] }
    post "/api/shopee_shops/connect", params: { code: "c0de", shop_id: "777", state: state }, headers: auth_headers(admin)

    expect(response).to have_http_status(:ok)
    expect(json["shop"]).to include("shop_id" => 777, "name" => "Loja Teste", "status" => "active", "env" => "sandbox")
    shop = company.shopee_shops.first
    expect(shop.access_token).to eq("tok")
    expect(ShopeeShop.connection.select_value("SELECT access_token FROM shopee_shops")).not_to include("tok") # criptografado
    expect(ShopeeOauthState.count).to eq(0)

    stubs.get("/api/v2/product/get_item_list") { [ 200, {}, { response: { item: [ { item_id: 11 }, { item_id: 12 } ], has_next_page: false } }.to_json ] }
    stubs.get("/api/v2/product/get_item_base_info") do
      [ 200, {}, { response: { item_list: [
        { item_id: 11, item_name: "Stick BR01", item_sku: "SKU-1", item_status: "NORMAL", price_info: [ { current_price: 59.9, original_price: 69.9 } ],
          stock_info_v2: { summary_info: { total_available_stock: 7 } }, image: { image_url_list: [ "https://img/1.jpg" ] } },
        { item_id: 12, item_name: "Stick BR02", item_status: "UNLIST", price_info: [ { current_price: 49.9 } ] } ] } }.to_json ]
    end
    perform_enqueued_jobs

    get "/api/shopee_shops/#{shop.id}/items", headers: auth_headers(member)
    expect(json["total"]).to eq(2)
    expect(json["items"].first).to include("item_id" => 11, "name" => "Stick BR01", "sku" => "SKU-1", "price" => 59.9, "stock" => 7, "status" => "NORMAL")

    get "/api/shopee_shops", headers: auth_headers(member)
    expect(json).to include("configured" => true)
    expect(json["shops"].first).to include("items" => 2)
  end

  it "state de outro usuário ou vencido não conecta" do
    other = create(:user, :admin, company: company)
    st = ShopeeOauthState.create!(state: "s1", company: company, user: other)
    post "/api/shopee_shops/connect", params: { code: "x", shop_id: "1", state: st.state }, headers: auth_headers(admin)
    expect(response).to have_http_status(:forbidden)

    post "/api/shopee_shops/connect", params: { code: "x", shop_id: "1", state: "nao-existe" }, headers: auth_headers(admin)
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "token vencido é renovado; renovação recusada marca a loja para reconectar" do
    shop = company.shopee_shops.create!(shop_id: 9, access_token: "velho", refresh_token: "ref", expires_at: 1.minute.from_now)
    stubs.post("/api/v2/auth/access_token/get") { [ 200, {}, { access_token: "novo", refresh_token: "ref2", expire_in: 14_400 }.to_json ] }
    Shopee::OAuth.refresh!(shop)
    expect(shop.reload).to have_attributes(access_token: "novo", refresh_token: "ref2", status: "active")

    stubs2 = Faraday::Adapter::Test::Stubs.new
    stubs2.post("/api/v2/auth/access_token/get") { [ 200, {}, { error: "error_auth", message: "Invalid refresh_token" }.to_json ] }
    bad = Shopee::Client.new(http: Faraday.new(url: "https://x") { |f| f.adapter :test, stubs2 })
    expect { Shopee::OAuth.refresh!(shop, client: bad, force: true) }.to raise_error(Shopee::Client::AuthError)
    expect(shop.reload.status).to eq("reauth_required")
  end

  it "Painel do Lunna: só o administrador da plataforma grava as chaves; a key nunca volta inteira" do
    get "/api/admin/shopee", headers: auth_headers(admin)
    expect(response).to have_http_status(:forbidden) # administrador da empresa não é da plataforma

    root = create(:user, :admin, company: company, platform_admin: true)
    patch "/api/admin/shopee", params: { shopee_partner_id: "2009999", shopee_partner_key: "segredo-novo-1234", shopee_env: "live" }, headers: auth_headers(root)
    expect(json["shopee"]).to include("partner_id" => "2009999", "key_hint" => "…1234", "env" => "live", "configured" => true)
    expect(response.body).not_to include("segredo-novo")

    patch "/api/admin/shopee", params: { shopee_partner_id: "abc" }, headers: auth_headers(root)
    expect(response).to have_http_status(:unprocessable_content)
  end
end
