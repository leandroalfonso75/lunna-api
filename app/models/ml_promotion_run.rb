# Uma execução da rotina das 03:00 da seção Promoções (ver Painel::PromotionRoutine).
class MlPromotionRun < ApplicationRecord
  MODES = %w[simulation apply].freeze

  belongs_to :ml_account
  belongs_to :user, optional: true
  has_many :actions, class_name: "MlPromotionAction", foreign_key: :run_id, inverse_of: :run, dependent: :delete_all

  validates :mode, inclusion: { in: MODES }

  STALE_AFTER = 1.hour # uma rodada leva minutos; "em andamento" há mais de 1 h é uma rodada que o reinício interrompeu
  INTERRUPTED = "interrompida"

  # Rodada que ficou "em andamento" porque o Docker ou o computador reiniciou no meio (02/12/2026: a de 01/12 02:00
  # ficou assim): marca como interrompida, para não parecer que a rotina ainda está rodando nem confundir o histórico.
  def self.close_stale!(account, now: Time.current)
    account.ml_promotion_runs.where(status: "running").where(started_at: ...(now - STALE_AFTER))
           .update_all(status: INTERRUPTED, finished_at: now, error: "interrompida: o Lunna reiniciou durante a rodada", updated_at: now)
  end
end
