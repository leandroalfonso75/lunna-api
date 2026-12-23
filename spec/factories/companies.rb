FactoryBot.define do
  factory :company do
    sequence(:name) { |n| "Empresa #{n}" }
    # créditos para imagens com IA (22/12/2026): nos testes, sem cobrança por padrão; os de créditos usam :pays_images
    images_free { true }

    trait :pays_images do
      images_free { false }
    end

    trait :with_ai do
      openrouter_api_key { "sk-or-v1-fake-key-1234" }
      ai_model { "anthropic/claude-sonnet-4.5" }
    end
  end
end
