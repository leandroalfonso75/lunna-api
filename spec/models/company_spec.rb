require "rails_helper"

RSpec.describe Company, type: :model do
  it "é válida com os defaults da factory" do
    expect(build(:company)).to be_valid
  end

  it "exige name" do
    company = build(:company, name: nil)

    expect(company).not_to be_valid
    expect(company.errors[:name]).to be_present
  end

  it "exige tax_pct entre 0 e 100" do
    expect(build(:company, tax_pct: -0.1)).not_to be_valid
    expect(build(:company, tax_pct: 100.1)).not_to be_valid
    expect(build(:company, tax_pct: 0)).to be_valid
    expect(build(:company, tax_pct: 100)).to be_valid
  end

  it "exige min_margin_pct entre 0 e 100" do
    expect(build(:company, min_margin_pct: -0.1)).not_to be_valid
    expect(build(:company, min_margin_pct: 100.1)).not_to be_valid
  end

  it "exige abc_cut_a > 0" do
    expect(build(:company, abc_cut_a: 0)).not_to be_valid
  end

  it "exige abc_cut_b <= 100" do
    expect(build(:company, abc_cut_b: 100.1)).not_to be_valid
    expect(build(:company, abc_cut_b: 100)).to be_valid
  end

  it "exige abc_cut_a < abc_cut_b" do
    company = build(:company, abc_cut_a: 95, abc_cut_b: 80)

    expect(company).not_to be_valid
    expect(company.errors[:abc_cut_a]).to be_present
  end

  it "aceita abc_cut_a igual a abc_cut_b como inválido (não é menor)" do
    expect(build(:company, abc_cut_a: 80, abc_cut_b: 80)).not_to be_valid
  end

  it "exige group_up_pct >= 0" do
    expect(build(:company, group_up_pct: -0.1)).not_to be_valid
    expect(build(:company, group_up_pct: 0)).to be_valid
  end

  it "exige group_down_pct <= 0" do
    expect(build(:company, group_down_pct: 0.1)).not_to be_valid
    expect(build(:company, group_down_pct: 0)).to be_valid
  end

  describe "ai_model (id OpenRouter, DECISOES §10)" do
    it "aceita ids no formato fornecedor/modelo" do
      expect(build(:company, ai_model: "anthropic/claude-sonnet-4.5")).to be_valid
      expect(build(:company, ai_model: "openai/gpt-4o:online")).to be_valid
      expect(build(:company, ai_image_model: "https://mcp.openrouter.ai/mcp")).not_to be_valid # endereço não é modelo
    end

    it "rejeita sem barra, com espaço, ou muito longo" do
      expect(build(:company, ai_model: "claude")).not_to be_valid
      expect(build(:company, ai_model: "a b/c")).not_to be_valid
      expect(build(:company, ai_model: "f/#{'m' * 119}")).not_to be_valid # 121 chars, formato válido
    end

    it "vazio normaliza para nil (é opcional)" do
      company = create(:company, ai_model: "  ")

      expect(company.ai_model).to be_nil
    end
  end

  describe "openrouter_api_key" do
    it "fica cifrada no banco (a coluna bruta não é a chave)" do
      company = create(:company, :with_ai)

      raw_value = ActiveRecord::Base.connection.select_value(
        "SELECT openrouter_api_key FROM companies WHERE id = #{ActiveRecord::Base.connection.quote(company.id)}"
      )

      expect(raw_value).to be_present
      expect(raw_value).not_to eq(company.openrouter_api_key)
      expect(company.reload.openrouter_api_key).to eq("sk-or-v1-fake-key-1234")
    end
  end

  describe "#ai_configured?" do
    it "segue a IA única do Lunna (chave no Painel do Lunna), não a chave da empresa" do
      expect(build(:company)).to be_ai_configured
      PlatformSetting.current.update!(openrouter_api_key: nil)
      expect(build(:company, :with_ai)).not_to be_ai_configured
    end
  end
end
