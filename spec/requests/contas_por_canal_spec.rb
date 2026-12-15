require "rails_helper"

# Menu por conta e configurações por conta (15/12/2026, pedido do dono).
RSpec.describe "Contas de canal de venda", type: :request do
  let(:company) { create(:company, tax_pct: 10, fixed_expenses_pct: 0) }
  let(:member) { create(:user, company: company) }
  let(:admin) { create(:user, :admin, company: company) }
  let(:a1) { create(:ml_account, company: company, nickname: "LOJA A") }
  let(:a2) { create(:ml_account, company: company, nickname: "LOJA B") }

  def sale(id, account, price)
    MlOrder.create!(order_id: id, ml_account: account, status: "paid", date_created: 2.days.ago, total_amount: price, paid_amount: price,
                    buyer_nickname: "C#{id}", payload: { "payments" => [ { "id" => 1, "status" => "approved" } ] })
    MlOrderItem.create!(order_id: id, item_id: "MLB#{id}", sku: "SKU-A", title: "Produto", quantity: 1, unit_price: price, sale_fee: 0)
  end

  describe "Todas as contas (seções gerais)" do
    before do
      create(:olist_product, company: company, sku: "SKU-A", cost_price: 10, status: "A", kind: "S")
      a2.update!(settings: { "tax_pct" => 20 })
      sale(1, a1, 100.0)
      sale(2, a2, 100.0)
    end

    it "soma as vendas das contas, cada venda com o imposto da sua conta" do
      get "/api/sales", params: { account_id: "all" }, headers: auth_headers(member)
      expect(response).to have_http_status(:ok)
      expect(json["summary"]).to include("orders" => 2, "revenue" => 200.0)
      taxes = json["sales"].to_h { |s| [ s["order_id"], s["economics"]["tax"] ] }
      expect(taxes).to eq(1 => 10.0, 2 => 20.0)

      get "/api/sales", params: { account_id: a2.id }, headers: auth_headers(member)
      expect(json["summary"]).to include("orders" => 1, "revenue" => 100.0)
    end

    it "Visão geral, Estoque e Financeiro aceitam todas as contas; o Financeiro diz que o imposto é de cada conta" do
      get "/api/painel", params: { account_id: "all" }, headers: auth_headers(member)
      expect(response).to have_http_status(:ok)
      get "/api/stock/depot", params: { account_id: "all" }, headers: auth_headers(member)
      expect(response).to have_http_status(:ok)
      get "/api/finance", params: { account_id: "all" }, headers: auth_headers(member)
      expect(response).to have_http_status(:ok)
      expect(json.to_s).to include("imposto de cada conta")
    end

    it "seções por conta e ações recusam todas as contas" do
      a1
      get "/api/questions", params: { account_id: "all" }, headers: auth_headers(member)
      expect(response).to have_http_status(:unprocessable_content)
      expect(json["errors"].join).to include("Escolha uma conta")
    end
  end

  describe "configurações por conta" do
    it "cada conta tem as suas (padrão: as da empresa); validação igual à da empresa; copiar de outra conta" do
      expect(a1.setting(:tax_pct).to_f).to eq(10.0)

      patch "/api/ml_accounts/#{a1.id}/settings", params: { tax_pct: 6.5, min_margin_pct: 12, promo_schedule_days: [ 1, 2 ] }, headers: auth_headers(admin)
      expect(response).to have_http_status(:ok), json.inspect
      expect(json["ml_account"]["settings"]).to include("tax_pct" => 6.5, "min_margin_pct" => 12.0, "promo_schedule_days" => [ 1, 2 ])
      expect(a2.reload.setting(:tax_pct).to_f).to eq(10.0) # a outra conta não muda
      expect(company.reload.tax_pct.to_f).to eq(10.0)      # nem a empresa

      patch "/api/ml_accounts/#{a1.id}/settings", params: { tax_pct: 150 }, headers: auth_headers(admin)
      expect(response).to have_http_status(:unprocessable_content)

      post "/api/ml_accounts/#{a2.id}/settings/copy", params: { from_account_id: a1.id }, headers: auth_headers(admin)
      expect(response).to have_http_status(:ok)
      expect(a2.reload.setting(:tax_pct).to_f).to eq(6.5)
      expect(a2.setting(:promo_schedule_days)).to eq([ 1, 2 ])

      patch "/api/ml_accounts/#{a1.id}/settings", params: { tax_pct: 1 }, headers: auth_headers(member)
      expect(response).to have_http_status(:forbidden)
    end

    it "a empresa vista pela conta é só leitura e mantém o resto da empresa" do
      a1.update!(settings: { "min_margin_pct" => 20 })
      view = a1.settings_company
      expect(view.id).to eq(company.id)
      expect(view.min_margin_pct.to_f).to eq(20.0)
      expect(view.tax_pct.to_f).to eq(10.0)
      expect(view).to be_readonly
    end
  end
end
