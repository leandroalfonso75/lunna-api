# Qual regra de escolha das promoções vale (companies.promo_engine): "atual" ou "nova" (ver PromotionEvaluator).
# `with("nova") { ... }` troca a regra só dentro do bloco, sem gravar nada (comparação "hoje × proposta").
module Painel
  module PromotionEngine
    ENGINES = %w[atual nova].freeze
    KEY = :lunna_promotion_engine

    def self.for(company)
      Thread.current[KEY].presence || company&.promo_engine.presence || "atual"
    end

    def self.with(engine)
      raise ArgumentError, "regra desconhecida: #{engine}" unless ENGINES.include?(engine.to_s)

      before = Thread.current[KEY]
      Thread.current[KEY] = engine.to_s
      yield
    ensure
      Thread.current[KEY] = before
    end
  end
end
