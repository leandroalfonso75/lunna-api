# Configuração da plataforma Lunna (uma linha): a IA única (chave da OpenRouter e modelos), editada só no Painel do Lunna.
class PlatformSetting < ApplicationRecord
  MODEL_FORMAT = Company::AI_MODEL_FORMAT

  encrypts :openrouter_api_key, :shopee_partner_key

  SHOPEE_ENVS = %w[sandbox live].freeze
  validates :shopee_env, inclusion: { in: SHOPEE_ENVS }

  normalizes :ai_text_model, :ai_vision_model, :ai_image_model, with: ->(v) { v.to_s.strip.presence }

  validates :ai_text_model, :ai_image_model, presence: true, format: { with: MODEL_FORMAT }, length: { maximum: 120 }
  validates :ai_vision_model, format: { with: MODEL_FORMAT }, length: { maximum: 120 }, allow_nil: true

  def self.current = first || create!

  def key_hint = openrouter_api_key.present? ? "…#{openrouter_api_key.last(4)}" : nil
  def shopee_key_hint = shopee_partner_key.present? ? "…#{shopee_partner_key.last(4)}" : nil
end
