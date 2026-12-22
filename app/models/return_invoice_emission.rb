# Nota fiscal de devolução emitida pelo Lunna no Olist (22/12/2026), para devoluções de vendas Agência/Flex cuja nota de
# venda saiu do Olist. Ver Olist::ReturnInvoice.
class ReturnInvoiceEmission < ApplicationRecord
  belongs_to :company
  belongs_to :ml_account
  belongs_to :user, optional: true

  STATUSES = %w[processando emitida erro].freeze
  # estoque depois da nota: mantido (o produto volta para venda), estornado (avariado), sem_lancamento (o Olist não
  # tinha lançado entrada para estornar), erro (a nota saiu, mas o estoque precisa ser conferido no Olist)
  STOCK = %w[mantido estornado sem_lancamento erro].freeze

  scope :blocking, -> { where(status: %w[processando emitida]) }

  def summary
    { id: id, status: status, restock: restock, number: number, serie: serie, access_key: access_key, sefaz_status: sefaz_status,
      link: link, cfop: cfop, sale_number: sale_number, sale_serie: sale_serie, stock_status: stock_status, amount: amount&.to_f,
      error: error, at: updated_at }
  end
end
