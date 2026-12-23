require "rails_helper"

RSpec.describe Billing::ApplyPayment do
  let(:company) { create(:company) }
  let(:sub) { Subscription.create!(company: company, status: "trialing", cycle: "monthly", trial_ends_at: 1.day.from_now) }
  let(:card) { { "creditCardNumber" => "2220", "creditCardBrand" => "VISA" } }

  it "paga: ativa, guarda o cartão e o período até o próximo vencimento" do
    described_class.call(sub, { "status" => "CONFIRMED", "dueDate" => "2026-12-15", "creditCard" => card }, next_due_date: "2027-01-15")

    expect(sub.reload).to have_attributes(status: "active", card_last4: "2220", card_brand: "VISA", last_payment_error: nil)
    expect(sub.current_period_ends_at.to_date).to eq(Date.new(2027, 1, 15))
  end

  it "sem o próximo vencimento, soma um ciclo ao vencimento pago (anual = 1 ano)" do
    sub.update!(cycle: "annual")
    described_class.call(sub, { "status" => "RECEIVED", "dueDate" => "2026-12-15" })

    expect(sub.reload.current_period_ends_at.to_date).to eq(Date.new(2027, 12, 15))
  end

  it "recusado na primeira cobrança: continua em teste (sem acesso quando o teste vence) e explica" do
    described_class.call(sub, { "status" => "PENDING", "dueDate" => "2026-12-15" }, event: "PAYMENT_CREDIT_CARD_CAPTURE_REFUSED")

    expect(sub.reload.status).to eq("trialing")
    expect(sub.last_payment_error).to include("Cadastre outro cartão")
  end

  it "vencida depois de já ter pago: pagamento em atraso (acesso continua)" do
    sub.update!(status: "active", current_period_ends_at: 1.day.ago)
    described_class.call(sub, { "status" => "OVERDUE", "dueDate" => "2026-12-15" })

    expect(sub.reload.status).to eq("past_due")
    expect(company.reload.access?).to be(true)
  end

  it "cortesia e cancelada não mudam por cobrança" do
    sub.update!(status: "courtesy")
    described_class.call(sub, { "status" => "CONFIRMED", "dueDate" => "2026-12-15" })

    expect(sub.reload.status).to eq("courtesy")
  end
  describe "créditos da assinatura (23/12/2026)" do
    include ActiveJob::TestHelper
    before { PlatformSetting.current.update!(credit_monthly: 20, credit_annual: 240) }

    it "primeira cobrança paga: o bônus só entra 7 dias depois; a renovação credita na hora" do
      paid = { "id" => "pay_1", "status" => "CONFIRMED", "dueDate" => "2026-12-15", "creditCard" => card }
      expect { described_class.call(sub, paid, next_due_date: "2027-01-15") }
        .to have_enqueued_job(Credits::SubscriptionBonusJob).with(sub.id, "pay_1", 20, false)
      expect(company.credit_lots.count).to eq(0)

      perform_enqueued_jobs
      expect(company.credit_lots.sum(:credits)).to eq(20)

      described_class.call(sub, paid.merge("id" => "pay_2"), next_due_date: "2027-02-15")
      expect(company.credit_lots.sum(:credits)).to eq(40)
    end

    it "anual: os 240 entram depois da carência; cancelada antes, não entra" do
      sub.update!(cycle: "annual")
      described_class.call(sub, { "id" => "pay_a", "status" => "CONFIRMED", "dueDate" => "2026-12-15", "creditCard" => card }, next_due_date: "2027-12-15")
      sub.update!(status: "canceled")
      perform_enqueued_jobs
      expect(company.credit_lots.count).to eq(0)

      sub.update!(status: "active")
      Credits::SubscriptionBonusJob.perform_now(sub.id, "pay_a", 240, true)
      expect(company.credit_lots.sum(:credits)).to eq(240)
    end
  end
end
