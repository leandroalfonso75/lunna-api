require "rails_helper"

RSpec.describe Ai::JsonChat do
  let(:company) { create(:company) }
  let(:url) { Ai::JsonChat::URL }

  it "usa a chave e o modelo da IA do Lunna (com fotos, o de ler fotos) e registra o custo por empresa" do
    PlatformSetting.current.update!(ai_vision_model: "anthropic/claude-sonnet-5")
    req = stub_request(:post, url).with { |r| JSON.parse(r.body)["model"] == "anthropic/claude-sonnet-5" && r.headers["Authorization"] == "Bearer sk-or-v1-fake-key-1234" }
      .to_return(status: 200, body: { choices: [ { message: { content: '{"ok":true}' } } ], usage: { prompt_tokens: 10, completion_tokens: 5, cost: 0.002 } }.to_json)

    expect(described_class.call(company, system: "s", user: "u", images: [ "https://x/1.jpg" ], feature: "rascunho_produto")).to eq("ok" => true)
    expect(req).to have_been_requested
    expect(AiUsage.last).to have_attributes(company_id: company.id, feature: "rascunho_produto", cost_usd: 0.002, prompt_tokens: 10)
  end

  it "modelo que saiu da OpenRouter: mensagem clara para o usuário e alerta no Painel" do
    stub_request(:post, url).to_return(status: 404, body: { error: { message: "no longer available" } }.to_json)

    expect { described_class.call(company, system: "s", user: "u") }.to raise_error(Ai::JsonChat::Error, Ai::Platform::UNAVAILABLE)
    expect(PlatformSetting.current).to have_attributes(ai_alert_model: "anthropic/claude-sonnet-4.5")
  end

  it "sem chave: mensagem clara, sem chamada" do
    PlatformSetting.current.update!(openrouter_api_key: nil)
    expect { described_class.call(company, system: "s", user: "u") }.to raise_error(Ai::JsonChat::Error, Ai::Platform::UNAVAILABLE)
    expect(WebMock).not_to have_requested(:post, url)
  end
end
