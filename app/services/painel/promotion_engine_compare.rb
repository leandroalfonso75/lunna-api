# "Hoje × proposta" (09/12/2026): o que a rotina diária faria em cada anúncio com a regra de sempre e com a regra nova,
# sobre as mesmas ofertas já lidas do Mercado Livre. Roda a rotina em simulação dentro de uma transação desfeita no fim:
# nada fica gravado e nada vai para o ML.
module Painel
  class PromotionEngineCompare
    Decision = Struct.new(:kind, :to_name, :to_type, :to_price, :to_margin_pct, :to_profit, :effective_at, :reason, keyword_init: true)

    def self.call(account) = new(account).call

    def initialize(account)
      @account = account
    end

    # => [ { item:, current: {name, type, price, margin_pct, profit}, atual: Decision, nova: Decision, changed: bool } ]
    def call
      atual = decisions("atual")
      nova = decisions("nova")
      items = @account.ml_items.where(item_id: (atual.keys + nova.keys).uniq).index_by(&:item_id)
      current = current_promotions(items.keys)
      items.values.sort_by { |i| [ i.title.to_s, i.item_id ] }.map do |item|
        a = atual[item.item_id] || keep
        n = nova[item.item_id] || keep
        { item: item, current: current[item.item_id], atual: a, nova: n, changed: signature(a) != signature(n) }
      end
    end

    private

    def keep = Decision.new(kind: "manter", reason: "mantém como está")

    def signature(d) = [ d.kind == "pular" ? "manter" : d.kind, d.to_type, d.to_name, d.to_price&.round(2) ]

    def decisions(engine)
      out = {}
      PromotionEngine.with(engine) do
        ActiveRecord::Base.transaction do
          routine = PromotionRoutine.new(@account, "simulation", "comparacao", nil)
          run = routine.call(sync: false)
          @account.ml_items.where(status: "active").pluck(:item_id).each { |id| out[id] = nil }
          run.actions.order(:id).each do |a|
            out[a.item_id] = Decision.new(kind: a.kind, to_name: a.to_name, to_type: a.to_type, to_price: a.to_price&.to_f,
                                          to_margin_pct: a.to_margin_pct&.to_f, to_profit: a.to_profit&.to_f,
                                          effective_at: a.effective_at, reason: a.error)
          end
          raise ActiveRecord::Rollback
        end
      end
      out
    end

    def current_promotions(item_ids)
      wanted = item_ids.to_set
      PromotionsQuery.evaluate_all(@account).each_with_object({}) do |ev, h|
        next unless wanted.include?(ev[:item].item_id)

        cur = ev[:current]
        h[ev[:item].item_id] = cur && { name: cur[:offer].name.presence || cur[:label], type: cur[:offer].promotion_type,
                                         price: cur[:price]&.to_f, margin_pct: cur[:margin_pct]&.to_f, profit: cur[:profit]&.to_f,
                                         finish: cur[:offer].finish_date, status: ev[:row].dig(:status, :label) }
      end
    end
  end
end
