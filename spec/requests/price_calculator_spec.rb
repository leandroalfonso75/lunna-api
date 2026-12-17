require "rails_helper"

# Calculadora de Preços (17/12/2026). O Mercado Livre é dublê: tarifa de 12% + R$ 6 abaixo de R$ 79 e frete que sobe
# a partir de R$ 79 (as faixas de preço que fazem o cálculo precisar de aproximações).
RSpec.describe "/api/price_calculator", type: :request do
  let(:company) { create(:company, tax_pct: 10, fixed_expenses_pct: 5, min_margin_pct: 15) }
  let(:admin) { create(:user, :admin, company: company) }
  let(:account) { create(:ml_account, company: company, nickname: "LOJA_A") }
  let(:ml) { instance_double(Ml::Client) }

  before do
    account
    allow_any_instance_of(Painel::PriceCalculator).to receive(:client).and_return(ml)
    allow(ml).to receive(:listing_prices) do |price:, **|
      fixed = price < 79 ? 6.0 : 0.0
      { "sale_fee_amount" => (price * 0.12 + fixed).round(2), "sale_fee_details" => { "percentage_fee" => 12, "fixed_fee" => fixed } }
    end
    allow(ml).to receive(:shipping_free_estimate) do |item_price:, **|
      { "coverage" => { "all_country" => { "list_cost" => item_price < 79 ? 8.0 : 20.0, "billable_weight" => 600 } } }
    end
  end

  def body(extra = {})
    { cost: "40", weight_kg: "0,5", height: 10, width: 15, length: 20, category_id: "MLB1", ads_pct: "5",
      channels: [ { account_id: account.id, listing_type: "gold_special" } ] }.merge(extra)
  end

  it "canais conectados com a configuração da conta e os que ainda não são" do
    get "/api/price_calculator/context", headers: auth_headers(admin)

    expect(json["channels"].first).to include("nickname" => "LOJA_A", "tax_pct" => 10.0, "fixed_expenses_pct" => 5.0, "min_margin_pct" => 15.0)
    expect(json["other_channels"].map { |c| c["label"] }).to include("Shopee", "Amazon")
    expect(json["other_channels"].find { |c| c["key"] == "shopee" }).to include("connected" => false)

    company.shopee_shops.create!(shop_id: 5, shop_name: "Loja SP", access_token: "t", refresh_token: "r")
    get "/api/price_calculator/context", headers: auth_headers(admin)
    expect(json["other_channels"].find { |c| c["key"] == "shopee" }).to include("connected" => true, "shops" => [ "Loja SP" ])
  end

  it "preço sugerido fecha a margem desejada depois de Ads, mesmo atravessando a faixa de R$ 79" do
    post "/api/price_calculator/quote", params: body, headers: auth_headers(admin), as: :json

    ch = json["channels"].first
    res = ch["result"]
    expect(ch["suggested_rounded"].to_s).to end_with(".9")
    expect(res["price"]).to eq(ch["suggested_rounded"])
    expect(res["margin_after_ads_pct"]).to be >= 15.0
    expect(res["shipping"]["amount"]).to eq(20.0) # acima de R$ 79
    expect(res["fee"]).to include("pct" => 12.0)
    # lucro = preço − tarifa − frete − imposto (10%) − despesas (5%) − custo; pós Ads tira 5%
    p = res["price"]
    expected = (p - (p * 0.12) - 20 - p * 0.10 - p * 0.05 - 40).round(2)
    expect(res["profit_before_ads"]).to be_within(0.02).of(expected)
    expect(res["profit_after_ads"]).to be_within(0.02).of(expected - p * 0.05)
  end

  it "no preço escolhido pelo usuário mostra prejuízo e abaixo da mínima; imposto e margem podem ser trocados" do
    post "/api/price_calculator/quote", params: body(tax_pct: "4", target_margin_pct: "20",
      channels: [ { account_id: account.id, listing_type: "gold_pro", price: "50" } ]), headers: auth_headers(admin), as: :json

    ch = json["channels"].first
    expect(ch["rates"]).to include("tax" => 4.0, "target" => 20.0, "min" => 15.0)
    expect(ch["result"]).to include("price" => 50.0, "loss" => true, "below_min" => true)
    expect(ch["result"]["fee"]["amount"]).to eq(12.0) # 12% + R$ 6 abaixo de R$ 79
    expect(ch["listing_label"]).to eq("Premium")
  end

  it "sem categoria e sem medidas avisa; frete e tarifa manuais valem no lugar da API" do
    post "/api/price_calculator/quote", params: body(category_id: "", weight_kg: "",
      channels: [ { account_id: account.id, price: "100" } ]), headers: auth_headers(admin), as: :json
    expect(json["channels"].first["warnings"].join).to include("Escolha a categoria", "peso e medidas")

    post "/api/price_calculator/quote", params: body(category_id: "",
      channels: [ { account_id: account.id, price: "100", fee_pct: "15", shipping: "manual", shipping_cost: "12,50" } ]), headers: auth_headers(admin), as: :json
    res = json["channels"].first["result"]
    expect(res["fee"]).to include("amount" => 15.0, "source" => "informada por você")
    expect(res["shipping"]).to include("amount" => 12.5, "source" => "informado por você")
  end
end
