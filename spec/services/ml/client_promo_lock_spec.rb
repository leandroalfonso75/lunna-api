require "rails_helper"

RSpec.describe "Trava de escrita de promoções (LUNNA_ML_PROMO_WRITES=off)" do
  around do |ex|
    old = ENV["LUNNA_ML_PROMO_WRITES"]
    ENV["LUNNA_ML_PROMO_WRITES"] = "off"
    ex.run
  ensure
    ENV["LUNNA_ML_PROMO_WRITES"] = old
  end

  let(:client) { Ml::Client.new(access_token: "tok") }

  it "não envia entrada nem saída de promoção ao Mercado Livre" do
    expect(client).not_to receive(:write)
    expect { client.join_promotion("MLB1", { promotion_type: "DEAL" }) }.to raise_error(Ml::Client::PromoWritesBlocked)
    expect { client.leave_promotion("MLB1", promotion_type: "DEAL") }.to raise_error(Ml::Client::PromoWritesBlocked)
  end

  it "força a rotina para simulação e desliga a checagem de hora em hora" do
    account = create(:ml_account)
    routine = Painel::PromotionRoutine.new(account, "apply", "agendada", nil)
    expect(routine.instance_variable_get(:@mode)).to eq("simulation")
    expect(Painel::PromotionRoutine.lost_check(account)).to be_nil
  end
end
