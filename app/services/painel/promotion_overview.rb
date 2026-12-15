# Aba Resumo da seção Promoções (09/12/2026): o essencial para quem não tem tempo de analisar.
# - a regra e a rotina (ligada?, modo, horário, última e próxima rodada);
# - o que o Lunna resolveu sozinho nos últimos 7 dias (rotina e novas tentativas), separando o simulado;
# - as últimas mudanças, em frases.
module Painel
  class PromotionOverview
    TZ = "America/Sao_Paulo".freeze
    DAYS = 7
    RECENT = 12
    KIND_LABELS = { "aderir" => "entrou em", "trocar" => "trocou para", "ajustar_preco" => "ajustou o preço de",
                    "agendar" => "programou", "sair" => "saiu de" }.freeze

    def self.call(account, now: Time.current) = new(account, now).call

    def initialize(account, now)
      @account = account
      @company = account.settings_company
      @now = now.in_time_zone(TZ)
    end

    def call
      { engine: PromotionEngine.for(@company), writes_blocked: Ml::Client.promo_writes_blocked?, routine: routine, week: week, recent: recent }
    end

    private

    def routine
      last = @account.ml_promotion_runs.where(trigger: "agendada").order(started_at: :desc).first
      { enabled: @company.promo_routine_enabled, mode: Ml::Client.promo_writes_blocked? ? "simulation" : @company.promo_routine_mode,
        hour: @company.promo_schedule_hour, days: @company.promo_schedule_days,
        last_run: last && { at: last.started_at, mode: last.mode, status: last.status, totals: last.totals },
        next_at: next_at }
    end

    def next_at
      return nil unless @company.promo_routine_enabled && @company.promo_schedule_days.present?

      (0..7).each do |d|
        day = (@now + d.days).change(hour: @company.promo_schedule_hour, min: 0, sec: 0)
        return day if day > @now && @company.promo_schedule_days.include?(day.wday)
      end
      nil
    end

    def week
      scope = @account.ml_promotion_actions.where(created_at: (@now - DAYS.days)..).where(user_id: nil)
      real = scope.where(source: %w[rotina lote], ok: true).group(:kind).count
      sim = scope.where(source: "simulacao", ok: true).group(:kind).count
      { days: DAYS,
        done: MlPromotionAction::CHANGE_KINDS.index_with { |k| real[k].to_i },
        simulated: MlPromotionAction::CHANGE_KINDS.index_with { |k| sim[k].to_i },
        refused: scope.where(source: %w[rotina lote], ok: false).where.not(kind: %w[pular revisar]).count }
    end

    def recent
      acts = @account.ml_promotion_actions.where(kind: MlPromotionAction::CHANGE_KINDS, ok: true).order(created_at: :desc).limit(RECENT).to_a
      titles = @account.ml_items.where(item_id: acts.map(&:item_id)).pluck(:item_id, :title).to_h
      acts.map do |a|
        { id: a.id, item_id: a.item_id, title: titles[a.item_id], kind: a.kind, source: a.source, at: a.created_at,
          simulated: a.source == "simulacao", text: sentence(a) }
      end
    end

    def sentence(a)
      to = [ a.to_name, a.to_price && brl(a.to_price) ].compact.join(" a ")
      from = [ a.from_name, a.from_price && brl(a.from_price) ].compact.join(" a ")
      case a.kind
      when "sair" then "saiu de #{from.presence || 'uma promoção'}"
      when "agendar"
        at = a.effective_at && " para #{a.effective_at.in_time_zone(TZ).strftime('%d/%m')}"
        "programou #{to.presence || 'a melhor oferta'}#{at}"
      when "ajustar_preco" then "ajustou o preço de #{a.to_name || a.from_name} de #{a.from_price && brl(a.from_price)} para #{a.to_price && brl(a.to_price)}"
      else "#{KIND_LABELS.fetch(a.kind, a.kind)} #{to}"
      end
    end

    def brl(v) = "R$ #{format('%.2f', v.to_f).tr('.', ',')}"
  end
end
