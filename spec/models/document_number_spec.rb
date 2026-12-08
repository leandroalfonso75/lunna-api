require "rails_helper"

RSpec.describe DocumentNumber do
  it "valida CPF e CNPJ pelos dígitos verificadores, com ou sem pontuação" do
    expect(described_class.valid?("529.982.247-25")).to be(true)
    expect(described_class.valid?("52998224724")).to be(false)
    expect(described_class.valid?("11.222.333/0001-81")).to be(true)
    expect(described_class.valid?("11222333000180")).to be(false)
    expect(described_class.valid?("111.111.111-11")).to be(false)
    expect(described_class.valid?("123")).to be(false)
  end

  it "diz se é CPF ou CNPJ" do
    expect(described_class.kind("529.982.247-25")).to eq("cpf")
    expect(described_class.kind("11.222.333/0001-81")).to eq("cnpj")
  end
end
