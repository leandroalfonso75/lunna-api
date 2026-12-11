require "rails_helper"

RSpec.describe "Painel do Lunna › Inteligência artificial (/api/admin/ai)", type: :request do
  let(:company) { create(:company) }
  let(:root) { create(:user, :admin, company: company, platform_admin: true) }
  let(:client_admin) { create(:user, :admin, company: company) }
  let(:models) do
    { data: [ { id: "anthropic/claude-sonnet-5", architecture: { input_modalities: %w[text image], output_modalities: %w[text] } },
              { id: "x/so-texto", architecture: { input_modalities: %w[text], output_modalities: %w[text] } },
              { id: "google/gemini-3-pro-image", architecture: { input_modalities: %w[text image], output_modalities: %w[image text] } } ] }
  end

  before { stub_request(:get, Ai::Platform::MODELS_URL).to_return(status: 200, body: models.to_json) }

  it "só o administrador do Lunna vê e muda; a chave aparece só com os 4 últimos caracteres" do
    get "/api/admin/ai", headers: auth_headers(client_admin)
    expect(response).to have_http_status(:forbidden)

    patch "/api/admin/ai", params: { openrouter_api_key: "sk-or-v1-nova-abcd", ai_text_model: "anthropic/claude-sonnet-5",
                                     ai_image_model: "google/gemini-3-pro-image" }, headers: auth_headers(root), as: :json
    expect(response).to have_http_status(:ok)
    expect(json["ai"]).to include("configured" => true, "key_hint" => "…abcd", "text_model" => "anthropic/claude-sonnet-5")
    expect(response.body).not_to include("sk-or-v1-nova")
    expect(PlatformSetting.current.openrouter_api_key).to eq("sk-or-v1-nova-abcd")
  end

  it "confere o modelo na OpenRouter: inexistente, sem ler fotos ou sem gerar imagens não salva" do
    patch "/api/admin/ai", params: { ai_text_model: "x/nao-existe" }, headers: auth_headers(root), as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(json["errors"].first).to include("não existe")

    patch "/api/admin/ai", params: { ai_text_model: "x/so-texto" }, headers: auth_headers(root), as: :json
    expect(json["errors"].first).to include("não lê imagens")

    patch "/api/admin/ai", params: { ai_image_model: "x/so-texto" }, headers: auth_headers(root), as: :json
    expect(json["errors"].first).to include("não gera imagens")
  end

  it "mostra o consumo por empresa no mês e o alerta de modelo fora do ar" do
    AiUsage.create!(company: company, feature: "rascunho_produto", model: "m", cost_usd: 0.0123, created_at: Time.current)
    Ai::Platform.alert!("google/gemini-2.5-flash", "O modelo google/gemini-2.5-flash não está disponível")

    get "/api/admin/ai", headers: auth_headers(root)
    expect(json["usage"]["atual"]["companies"].first).to include("company" => company.name, "calls" => 1, "cost_usd" => 0.0123)
    expect(json["ai"]["alert"]).to include("model" => "google/gemini-2.5-flash")
  end
end
