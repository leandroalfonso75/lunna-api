require "rails_helper"

RSpec.describe Painel::PromotionSettings do
  let(:account) { create(:ml_account) }
  let!(:item) { create(:ml_item, ml_account: account, sku: "SKU-1") }
  let!(:twin) { create(:ml_item, ml_account: account, sku: "SKU-1") }

  it "com 'limites do produto valem para variações e SKU' (padrão), grava nos outros anúncios do SKU sem marcar nada" do
    described_class.update(account, item.item_id, { limit_mode: "margin", min_margin_pct: "12" }, nil)
    expect(account.ml_promotion_settings.find_by(item_id: twin.item_id).min_margin_pct.to_f).to eq(12.0)
  end

  it "only_this grava só no anúncio (exceção)" do
    described_class.update(account, item.item_id, { limit_mode: "margin", min_margin_pct: "12", only_this: "true" }, nil)
    expect(account.ml_promotion_settings.find_by(item_id: twin.item_id)).to be_nil
  end

  it "limite temporário com data: vale até o dia e depois volta o de sempre" do
    described_class.update(account, item.item_id, { limit_mode: "margin", min_margin_pct: "15", temp_limit_mode: "margin",
                                                    temp_min_margin_pct: "5", temp_until: "2026-12-20", only_this: "true" }, nil)
    s = account.ml_promotion_settings.find_by(item_id: item.item_id)
    expect(s).to have_attributes(temp_limit_mode: "margin", temp_until: Date.new(2026, 12, 20))
    expect(Painel::PromotionsQuery.temp_limit_active?(s, Date.new(2026, 12, 20))).to be(true)
    expect(Painel::PromotionsQuery.temp_limit_active?(s, Date.new(2026, 12, 21))).to be(false)

    described_class.update(account, item.item_id, { limit_mode: "margin", min_margin_pct: "15", clear_temp: "true", only_this: "true" }, nil)
    expect(s.reload.temp_until).to be_nil
  end
end
