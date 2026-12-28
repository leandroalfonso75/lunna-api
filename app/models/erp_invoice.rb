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
  # Notas que cobrem alguma destas vendas (a nota do carrinho cobre todas as vendas dele, 28/12/2026).
  scope :for_orders, lambda { |ids|
    list = Array(ids).map(&:to_s)
    where("erp_invoices.order_id::text = ANY (ARRAY[:ids]::text[]) OR EXISTS (SELECT 1 FROM jsonb_array_elements_text(erp_invoices.order_ids) e " \
          "WHERE e = ANY (ARRAY[:ids]::text[]))", ids: list.presence || [ "" ])
  }

  def covered_order_ids = (Array(order_ids).map(&:to_i) | [ order_id ]).sort

  def summary
    { id: id, status: status, order_ids: covered_order_ids, number: number, serie: serie, access_key: access_key, sefaz_status: sefaz_status,
      link: link, erp_order_number: erp_order_number, amount: amount&.to_f, value_mode: value_mode, error: error,
      at: updated_at }
  end
end
