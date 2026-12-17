class ErpInvoice < ApplicationRecord
  belongs_to :company
  belongs_to :ml_account
  belongs_to :user, optional: true

  STATUSES = %w[processando emitida erro].freeze
  # Situação da nota no Olist (POST /notas/{id}/emitir).
  SEFAZ = { 1 => "Pendente", 2 => "Emitida", 3 => "Cancelada", 4 => "Enviada, aguardando recibo", 5 => "Rejeitada",
            6 => "Autorizada", 7 => "Emitida DANFE", 8 => "Registrada", 9 => "Enviada, aguardando protocolo", 10 => "Denegada" }.freeze

  # Bloqueia nova emissão: nota já emitida ou em andamento (a que deu erro pode ser tentada de novo).
  scope :blocking, -> { where(status: %w[processando emitida]) }

  def summary
    { id: id, status: status, number: number, serie: serie, access_key: access_key, sefaz_status: sefaz_status,
      link: link, erp_order_number: erp_order_number, amount: amount&.to_f, value_mode: value_mode, error: error,
      at: updated_at }
  end
end
