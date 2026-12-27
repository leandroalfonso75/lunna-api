require "rails_helper"

RSpec.describe Painel::PromotionOverview do
  let(:account) { create(:ml_account) }

  it "resume a regra, a rotina e o que o Lunna fez sozinho nos últimos 7 dias, em frases" do
    create(:ml_item, ml_account: account, item_id: "MLB9", title: "Base X")
    account.ml_promotion_actions.create!(item_id: "MLB9", kind: "trocar", source: "rotina", ok: true, from_name: "12.12", from_price: 50,
                                         to_name: "Natal", to_price: 45)
    account.ml_promotion_actions.create!(item_id: "MLB9", kind: "aderir", source: "simulacao", ok: true, to_name: "Natal", to_price: 45)
    account.ml_promotion_actions.create!(item_id: "MLB9", kind: "trocar", source: "rotina", ok: true, created_at: 10.days.ago)

    out = described_class.call(account)
    expect(out).not_to have_key(:engine)
    expect(out[:week][:done]["trocar"]).to eq(1)
    expect(out[:week][:simulated]["aderir"]).to eq(1)
    expect(out[:recent].first).to include(title: "Base X", simulated: true)
    expect(out[:recent].map { |r| r[:text] }).to include("trocou para Natal a R$ 45,00")
  end
end
