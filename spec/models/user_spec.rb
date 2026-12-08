require "rails_helper"

RSpec.describe User, type: :model do
  it "é válido com os defaults da factory" do
    expect(build(:user)).to be_valid
  end

  it "normaliza o e-mail (strip + downcase)" do
    user = create(:user, email: "  Fulano@Example.com  ")

    expect(user.email).to eq("fulano@example.com")
  end

  it "exige e-mail único" do
    create(:user, email: "dup@example.com")
    other = build(:user, email: "DUP@example.com")

    expect(other).not_to be_valid
    expect(other.errors[:email]).to be_present
  end

  it "exige e-mail em formato válido" do
    expect(build(:user, email: "não-é-email")).not_to be_valid
  end

  it "exige senha forte: 8+ caracteres com maiúscula, minúscula, número e caractere especial" do
    expect(build(:user, password: "Sen@123")).not_to be_valid      # 7 caracteres
    expect(build(:user, password: "senha@123")).not_to be_valid    # sem maiúscula
    expect(build(:user, password: "SENHA@123")).not_to be_valid    # sem minúscula
    expect(build(:user, password: "Senha@abc")).not_to be_valid    # sem número
    expect(build(:user, password: "Senha1234")).not_to be_valid    # sem caractere especial
    expect(build(:user, password: "Senha@123")).to be_valid
  end

  describe "permissões" do
    it "administrador tem tudo, inclusive ver o CPF completo" do
      admin = build(:user, :admin)

      expect(admin.allows?("financeiro", "edit")).to be(true)
      expect(admin.can_view_full_doc?).to be(true)
    end

    it "membro novo sem escolha não vê nada; níveis desconhecidos viram sem acesso" do
      user = create(:user, permissions: { "vendas" => "view", "ads" => "edit", "financeiro" => "dono", "xyz" => "edit" })

      expect(user.permissions).not_to have_key("xyz")
      expect(user.allows?("vendas", "view")).to be(true)
      expect(user.allows?("vendas", "edit")).to be(false)
      expect(user.allows?("ads", "edit")).to be(true)
      expect(user.allows?("financeiro", "view")).to be(false)
      expect(user.can_view_full_doc?).to be(false)
    end
  end

  it "não exige senha mínima quando não está sendo alterada" do
    user = create(:user, password: "Senha@123")

    user.name = "Outro nome"

    expect(user).to be_valid
  end

  it "exige role em admin|member" do
    expect(build(:user, role: "root")).not_to be_valid
    expect(build(:user, role: "admin")).to be_valid
    expect(build(:user, role: "member")).to be_valid
  end

  describe "#admin?" do
    it "é true só pra role admin" do
      expect(build(:user, :admin)).to be_admin
      expect(build(:user, role: "member")).not_to be_admin
    end
  end
end
