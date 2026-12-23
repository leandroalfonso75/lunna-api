# Uma linha do extrato de créditos: entrada (+), uso (−, 1 por imagem gerada), devolução (+, falha técnica) e vencimento (−).
class CreditEntry < ApplicationRecord
  KINDS = %w[entrada uso devolucao vencimento].freeze
  belongs_to :company
  belongs_to :user, optional: true
  validates :kind, inclusion: { in: KINDS }
end
