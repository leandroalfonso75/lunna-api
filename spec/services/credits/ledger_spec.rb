require "rails_helper"

# Créditos para imagens com IA (22/12/2026): lotes que vencem, uso do que vence antes, devolução só por falha técnica.
RSpec.describe Credits::Ledger do
  let(:company) { create(:company, :pays_images) }

  it "entrada vira lote com validade; o uso gasta primeiro o que vence antes; a falha devolve no mesmo lote" do
    old = described_class.grant!(company, 2, source: "compra", description: "a")
    old.update!(expires_at: 1.month.from_now)
    novo = described_class.grant!(company, 5, source: "assinatura", description: "b")
    expect(novo.expires_at).to be_within(1.day).of(12.months.from_now)
    expect(described_class.balance(company)).to eq(7)

    entry = described_class.hold!(company, description: "Imagem")
    expect(old.reload.remaining).to eq(1)
    described_class.refund!(entry)
    described_class.refund!(entry) # uma vez só
    expect(old.reload.remaining).to eq(2)
    expect(company.credit_entries.pluck(:kind, :credits)).to eq([ [ "entrada", 2 ], [ "entrada", 5 ], [ "uso", -1 ], [ "devolucao", 1 ] ])
  end

  it "charge: gasta na imagem gerada; erro técnico devolve e repassa o erro; sem saldo para" do
    described_class.grant!(company, 1, source: "compra", description: "a")
    expect(described_class.charge(company, description: "ok") { :imagem }).to eq(:imagem)
    expect(described_class.balance(company)).to eq(0)
    expect { described_class.charge(company, description: "x") { :nunca } }.to raise_error(Credits::Insufficient)

    described_class.grant!(company, 1, source: "compra", description: "b")
    expect { described_class.charge(company, description: "falha") { raise Catalog::Images::OpenRouter::Error, "sem imagem" } }
      .to raise_error(Catalog::Images::OpenRouter::Error)
    expect(described_class.balance(company)).to eq(1)
  end

  it "empresa sem cobrança de créditos não gasta nem precisa de saldo" do
    company.update!(images_free: true)
    expect(described_class.charge(company, description: "x") { :ok }).to eq(:ok)
    expect(company.credit_entries).to be_empty
  end

  it "mesma referência não entra duas vezes; vencidos saem do saldo com linha no extrato" do
    described_class.grant!(company, 20, source: "assinatura", reference: "asaas:pay_1", description: "a")
    expect(described_class.grant!(company, 20, source: "assinatura", reference: "asaas:pay_1", description: "a")).to be_nil
    company.credit_lots.update_all(expires_at: 1.minute.ago)
    expect(described_class.balance(company)).to eq(0)
    described_class.expire!
    expect(company.credit_entries.last).to have_attributes(kind: "vencimento", credits: -20)
    expect(company.credit_lots.first.remaining).to eq(0)
  end
end
