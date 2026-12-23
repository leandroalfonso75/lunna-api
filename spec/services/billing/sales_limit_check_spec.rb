require "rails_helper"

# Limite de vendas do plano (contrato 3.3; 23/12/2026): só avisa, com 2 meses seguidos acima.
RSpec.describe Billing::SalesLimitCheck do
  let(:plan) { Plan.create!(name: "Início", key: "inicio", monthly_price: 147, annual_price: 1470, trial_days: 15, sales_limit: 2, text_limit: 150) }
  let(:company) { create(:company) }
  let(:account) { create(:ml_account, company: company) }
  let!(:sub) { Subscription.create!(company: company, plan: plan, status: "active", cycle: "monthly", price: 147) }

  def sales(month, n, pack: nil)
    n.times { |i| MlOrder.create!(order_id: rand(10**15), ml_account: account, status: "paid", pack_id: pack, date_created: month.in_time_zone("America/Sao_Paulo") + i.hours, total_amount: 10) }
  end

  it "conta o mês fechado (carrinho = 1 venda), soma meses seguidos acima e zera quando volta ao limite" do
    nov = Date.new(2026, 11, 1)
    dec = Date.new(2026, 12, 1)
    sales(nov, 3)
    described_class.call(nov)
    expect(sub.reload).to have_attributes(sales_last_month: 3, sales_over_months: 1)
    described_class.call(nov) # o mesmo mês não conta duas vezes
    expect(sub.reload.sales_over_months).to eq(1)

    sales(dec, 2)
    sales(dec, 2, pack: 99) # um carrinho com 2 pedidos = 1 venda
    described_class.call(dec)
    expect(sub.reload).to have_attributes(sales_last_month: 3, sales_over_months: 2)
    expect(sub.sales_over_months >= 2).to be(true)

    described_class.call(Date.new(2027, 1, 1))
    expect(sub.reload).to have_attributes(sales_last_month: 0, sales_over_months: 0)
  end
end
