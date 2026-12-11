# IA única do Lunna (10/12/2026): os testes partem com a chave e o modelo da plataforma configurados (sem chave de
# empresa). Quem testa "sem chave" apaga com `PlatformSetting.current.update!(openrouter_api_key: nil)`.
RSpec.configure do |config|
  config.before do
    PlatformSetting.current.update!(openrouter_api_key: "sk-or-v1-fake-key-1234", ai_text_model: "anthropic/claude-sonnet-4.5",
                                    ai_vision_model: nil, ai_image_model: "google/gemini-3-pro-image")
  end
end
