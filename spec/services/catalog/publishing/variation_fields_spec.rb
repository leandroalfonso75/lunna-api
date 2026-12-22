require "rails_helper"

# 22/12/2026: o tom das bases foi para COLOR e o ML não montou o seletor (Bases faciais varia por FOUNDATION_TONE).
RSpec.describe Catalog::Publishing::VariationFields do
  let(:bases) do
    { "id" => "MLB29871", "attributes" => [ { "id" => "COLOR", "name" => "Cor" }, { "id" => "FOUNDATION_TONE", "name" => "Tom", "variation" => true },
                                            { "id" => "GTIN", "name" => "EAN", "variation" => true }, { "id" => "SELLER_SKU", "name" => "SKU", "variation" => true } ] }
  end
  let(:roupas) do
    { "attributes" => [ { "id" => "COLOR", "name" => "Cor", "variation" => true }, { "id" => "SIZE", "name" => "Tamanho", "variation" => true } ] }
  end

  it "troca o campo que não monta variação pelo que a categoria usa" do
    expect(described_class.pick(bases, "Tom", "COLOR")).to eq("FOUNDATION_TONE")
    expect(described_class.pick(bases, "Tonalidade", "COLOR")).to eq("FOUNDATION_TONE") # o único de variação
    expect(described_class.pick(roupas, "Cor", "COLOR")).to eq("COLOR")
    expect(described_class.pick(roupas, "Tamanho", nil)).to eq("SIZE")
    expect(described_class.pick({ "attributes" => [ { "id" => "VOLTAGE", "name" => "Voltagem" } ] }, "Voltagem", "X")).to eq("VOLTAGE") # sem marcação: como antes
    expect(described_class.fit({ "category" => bases, "variation_attributes" => { "Tom" => "COLOR" } }, [ "Tom" ])["variation_attributes"]).to eq("Tom" => "FOUNDATION_TONE")
  end

  it "a conferência avisa quando o campo escolhido não serve para variação" do
    expect(described_class.problem(bases, "Tom", "COLOR")).to eq("O campo \"Cor\" não monta a escolha de variações nesta categoria: para a variação \"Tom\", use \"Tom\".")
    expect(described_class.problem(bases, "Tom", "FOUNDATION_TONE")).to be_nil
    sem_cor = bases.merge("attributes" => bases["attributes"].reject { |a| a["id"] == "COLOR" })
    expect(described_class.problem(sem_cor, "Tom", "COLOR")).to start_with("O campo \"Cor\" não monta")
    expect(described_class.problem({ "attributes" => [] }, "Tom", "COLOR")).to be_nil
  end
end
