require "rails_helper"

# Nome da conta acompanha o apelido do perfil no Mercado Livre (15/12/2026).
RSpec.describe Ml::Sync::Profile do
  let(:account) { create(:ml_account, nickname: "MV20260527163033") }
  let(:client) { instance_double(Ml::Client) }

  it "atualiza o nome da conta quando o apelido mudou no ML" do
    allow(client).to receive(:me).and_return({ "id" => account.seller_id, "nickname" => "MANUORTIZ" })
    expect(described_class.call(client, account)).to eq("MANUORTIZ")
    expect(account.reload.nickname).to eq("MANUORTIZ")
  end

  it "não muda nada quando é o mesmo apelido, vem vazio ou é de outro usuário" do
    allow(client).to receive(:me).and_return({ "id" => account.seller_id, "nickname" => "MV20260527163033" },
                                             { "id" => account.seller_id, "nickname" => "" },
                                             { "id" => 1, "nickname" => "OUTRO" })
    3.times { expect(described_class.call(client, account)).to be_nil }
    expect(account.reload.nickname).to eq("MV20260527163033")
  end

  it "guarda o tipo de documento do vendedor (CPF ou CNPJ): conta CPF manda a venda com DC-e" do
    allow(client).to receive(:me).and_return({ "id" => account.seller_id, "nickname" => account.nickname, "identification" => { "type" => "CPF" } })
    described_class.call(client, account)
    expect(account.reload).to have_attributes(doc_type: "CPF", content_declaration?: true, fiscal_document: "dce")
  end
  it "guarda se o perfil no ML tem Inscrição Estadual (orienta o perfil fiscal de conta CNPJ)" do
    allow(client).to receive(:me).and_return({ "id" => account.seller_id, "nickname" => account.nickname, "identification" => { "type" => "CNPJ" },
                                               "company" => { "state_tax_id" => "2410081015" } })
    described_class.call(client, account)
    expect(account.reload).to have_attributes(state_tax_id_present: true, effective_fiscal_profile: "pj_contribuinte", content_declaration?: false)
  end
end
