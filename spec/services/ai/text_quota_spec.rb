require "rails_helper"

# Limite de gerações de texto por IA do plano (23/12/2026): aviso em 80%, bloqueio em 100%; teste e cortesia.
RSpec.describe Ai::TextQuota do
  let(:plan) { Plan.create!(name: "Início", key: "inicio", monthly_price: 147, annual_price: 1470, trial_days: 15, text_limit: 5, trial_text_limit: 3, sales_limit: 500) }
  let(:company) { create(:company) }
  let!(:sub) { Subscription.create!(company: company, plan: plan, status: "active", cycle: "monthly", price: 147) }

  def use(n, feature: "perguntas") = n.times { AiUsage.create!(company: company, feature: feature, model: "m", ok: true, created_at: Time.current) }

  it "conta as gerações de texto do mês (sem a conferência da capa) e avisa em 80%" do
    use(3)
    use(2, feature: "checagem_capa")
    CatalogImageGeneration.create!(company: company, purpose: "titulo", model: "m", key_source: "platform", status: "conferida")
    expect(described_class.status(company)).to include(used: 4, limit: 5, warn: true, blocked: false)
  end

  it "bloqueia em 100%; no teste vale o limite do teste; cortesia não tem limite" do
    use(5)
    expect { described_class.check!(company) }.to raise_error(Ai::TextQuota::Exceeded)
    sub.update!(status: "trialing")
    expect(described_class.limit(company)).to eq(3)
    sub.update!(status: "courtesy")
    expect { described_class.check!(company) }.not_to raise_error
    expect(described_class.status(company)).to include(unlimited: true)
  end

  it "a chamada de texto da IA para antes de gastar quando o limite acabou" do
    use(5)
    http = instance_double(Faraday::Connection)
    expect(http).not_to receive(:post)
    expect { Ai::JsonChat.call(company, system: "s", user: "u", http: http, feature: "perguntas") }
      .to raise_error(Ai::JsonChat::Error, /limite de gerações de texto/)
  end
end
