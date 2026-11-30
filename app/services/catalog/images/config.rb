# Configuração das fotos com IA do "Criar Produto com IA" (29/11/2026).
#
# Chave: por padrão a da PLATAFORMA (ENV LUNNA_PLATFORM_OPENROUTER_KEY): quando o Lunna for vendido a outras lojas, as
# imagens são geradas sempre pela chave da plataforma e cobradas de cada conta com margem (cobrança ainda não feita;
# cada geração fica em CatalogImageGeneration com o custo real). companies.image_key_source = "company" usa a chave
# da empresa (Configurações › IA). Origem da chave, modelos e limite diário são da plataforma: não aparecem na tela.
module Catalog
  module Images
    class Config
      DEFAULT_IMAGE_MODEL = "google/gemini-3-pro-image" # teste de 29/11/2026: melhor fidelidade (alternativa: google/gemini-3.1-flash-image)
      DEFAULT_CHECK_MODEL = "anthropic/claude-sonnet-5.5" # teste de 29/11/2026: acertou as 5 conferências (inclusive "Lettu")
      PLATFORM_ENV = "LUNNA_PLATFORM_OPENROUTER_KEY"

      class Error < StandardError; end

      attr_reader :company

      def initialize(company) = @company = company

      def key_source = company.image_key_source == "company" ? "company" : "platform"
      def image_model = company.catalog_image_model.presence || DEFAULT_IMAGE_MODEL
      def check_model = company.catalog_image_check_model.presence || DEFAULT_CHECK_MODEL
      # textos das artes: o mesmo modelo forte da conferência (português correto, segue a regra de não inventar)
      def text_model = check_model
      # cenário das artes (sem produto, sem texto): modelo de imagem barato basta
      def background_model = "google/gemini-2.5-flash-image"
      # onde fica cada característica no recorte (chamadas da arte de benefício): visão com coordenadas
      def locate_model = "google/gemini-3.1-pro-preview" # caixas mais justas nas partes (chamadas e lupas)
      def daily_limit = company.image_daily_limit.to_i

      def key
        k = key_source == "company" ? company.openrouter_api_key : ENV[PLATFORM_ENV]
        return k if k.present?

        raise Error, key_source == "company" ? "Cadastre a chave da OpenRouter em Configurações › IA para gerar fotos." :
                                               "A geração de fotos ainda não está liberada para esta conta (chave da plataforma não configurada)."
      end

      # gerações pagas de cena hoje (horário de Brasília); as conferências não contam no limite
      def used_today
        start = Time.current.in_time_zone("America/Sao_Paulo").beginning_of_day
        CatalogImageGeneration.where(company: company, purpose: "cena", created_at: start..).count
      end

      def remaining_today = [ daily_limit - used_today, 0 ].max
    end
  end
end
