# Aceite do contrato de assinatura e da política de privacidade (23/12/2026). As versões vigentes ficam aqui: ao mudar
# o texto de /termos ou /privacidade, suba a versão (e o front mostra a mesma).
class TermsAcceptance < ApplicationRecord
  TERMS_VERSION = "2026-12-23b-minuta".freeze
  PRIVACY_VERSION = "2026-12-23-minuta".freeze

  belongs_to :company, optional: true
  belongs_to :user, optional: true
end
