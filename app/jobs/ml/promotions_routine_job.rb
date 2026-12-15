# Rotina automática da seção Promoções (config/recurring.yml dispara a cada hora cheia) e "Simular agora" da tela.
# Agendada: roda para cada conta ativa cuja empresa ligou a rotina e escolheu esta hora e este dia da semana
# (companies.promo_schedule_hour / promo_schedule_days, horário de Brasília), no modo escolhido. Se a execução do dia
# não aconteceu na hora marcada (conta sem autorização, falha), roda na próxima hora cheia do mesmo dia (Company#promo_due_for?).
# Nas outras horas, com a rotina em aplicação real: verificação só dos anúncios que ficaram sem promoção
# (Painel::PromotionRoutine.lost_check, 29/11/2026).
# Manual (account_id): roda só naquela conta, sempre em simulação.
module Ml
  class PromotionsRoutineJob < ApplicationJob
    queue_as :default

    def perform(account_id = nil, user_id = nil)
      if account_id
        account = MlAccount.active.find_by(id: account_id)
        Painel::PromotionRoutine.call(account, mode: "simulation", trigger: "manual", user: User.find_by(id: user_id)) if account
        return
      end

      MlAccount.active.includes(:company).find_each do |account|
        company = account.settings_company
        if company.promo_due_for?(account)
          Painel::PromotionRoutine.call(account, mode: company.promo_routine_mode, trigger: "agendada")
        elsif company.promo_lost_check?
          Painel::PromotionRoutine.lost_check(account) # nas outras horas: só anúncio que ficou sem promoção
        end
      rescue StandardError => e
        Rails.logger.error("Ml::PromotionsRoutineJob conta #{account.id}: #{e.class}: #{e.message}")
      end
    end
  end
end
