# Quantas imagens serão geradas e o custo aproximado, ANTES de gerar (18/12/2026). O custo por imagem vem do histórico
# real do modelo em uso (CatalogImageGeneration): geração + conferência, vezes as tentativas por imagem que ficou.
module Catalog
  module Images
    class Estimate
      WINDOW = 90.days
      MIN_SAMPLE = 10
      # sem histórico do modelo: valores medidos em produção até 18/12/2026
      DEFAULT_SCENE = 0.1352
      DEFAULT_CHECK = 0.0099
      DEFAULT_ATTEMPTS = 1.6
      DIRECTOR = 0.10 # projeto das artes com texto (uma vez por geração)
      MAX_ATTEMPTS = 2

      def initialize(config) = @config = config

      # images: imagens pagas; arts: quantas delas são artes com texto
      def call(images, arts: 0)
        extra = arts.positive? ? DIRECTOR : 0
        usd = images * per_try * attempts + extra
        max = images * per_try * MAX_ATTEMPTS + extra
        usd = max = 0 if images.zero?
        rate = Fx::UsdBrl.rate
        fits = (@config.remaining_today / attempts).floor
        { images: images, cost_usd: usd.round(2), cost_max_usd: max.round(2), usd_brl: rate,
          cost_brl: rate && (usd * rate).round(2), cost_max_brl: rate && (max * rate).round(2),
          remaining_today: @config.remaining_today, daily_limit: @config.daily_limit, fits_today: [ fits, images ].min,
          minutes: (images * attempts * 30 / 60.0).ceil, credits: credits(images) }
      end

      # Créditos para imagens com IA (22/12/2026): 1 por imagem gerada, inclusive as refeitas pela conferência (até
      # MAX_ATTEMPTS por imagem); o esperado segue as tentativas reais do modelo.
      def credits(images)
        company = @config.company
        { min: images, expected: (images * attempts).ceil, max: images * MAX_ATTEMPTS,
          balance: Credits::Ledger.balance(company), free: Credits::Ledger.free?(company) }
      end

      private

      def scope = CatalogImageGeneration.where(created_at: WINDOW.ago..)

      def scenes = @scenes ||= scope.where(purpose: "cena", model: @config.image_model).where.not(cost_usd: nil)

      def history? = scenes.count >= MIN_SAMPLE

      def per_try
        @per_try ||= history? ? scenes.average(:cost_usd).to_f + (scope.where(purpose: "conferencia").average(:cost_usd) || DEFAULT_CHECK).to_f : DEFAULT_SCENE + DEFAULT_CHECK
      end

      def attempts
        @attempts ||= begin
          kept = scenes.where(attempt: 1).count
          history? && kept.positive? ? (scenes.count.to_f / kept).clamp(1.0, MAX_ATTEMPTS.to_f) : DEFAULT_ATTEMPTS
        end
      end
    end
  end
end
