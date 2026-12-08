FactoryBot.define do
  factory :user do
    company
    sequence(:email) { |n| "user#{n}@example.com" }
    name { "Fulano" }
    password { "Senha@123" }
    role { "member" }
    # Como os membros que já existiam (migração de 08/12/2026): veem todas as seções, não alteram, sem CPF completo.
    permissions { Permissions::SECTIONS.keys.index_with { "view" } }

    trait :editor do
      permissions { Permissions::SECTIONS.keys.index_with { "edit" } }
    end

    trait :admin do
      role { "admin" }
    end
  end
end
