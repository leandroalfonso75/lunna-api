# Configuração das fotos com IA do "Criar Produto com IA" (29/11/2026).
#
# Desde 10/12/2026 (decisão do dono) a chave e os modelos são os da IA única do Lunna (Ai::Platform, Painel do Lunna):
# imagens com o modelo de imagens; conferência, textos das artes e localização das partes com o modelo de ler fotos.
# Cada geração continua em CatalogImageGeneration com o custo real. O limite diário segue por empresa.
module Catalog
  module Images
    class Config
      class Error < StandardError; end

      attr_reader :company

      def initialize(company) = @company = company

      # registro das gerações (CatalogImageGeneration#key_source): sempre a chave da plataforma
      def key_source = "platform"

      def image_model = Ai::Platform.image_model
      def check_model = Ai::Platform.vision_model
      # textos das artes: o mesmo modelo da conferência (português correto, segue a regra de não inventar)
      def text_model = check_model
      # cenário das artes (sem produto, sem texto)
      def background_model = image_model
      # onde fica cada característica no recorte (chamadas da arte de benefício): visão com coordenadas
      def locate_model = check_model
      def daily_limit = company.image_daily_limit.to_i

      def key
        Ai::Platform.key!
      rescue Ai::Platform::Unavailable => e
        raise Error, e.message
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
