# Nota de devolução automática (22/12/2026): quando o usuário clicou em "emitir nota"; o Lunna confere nos minutos seguintes.
class AddReturnInvoiceWatchAtToMlClaims < ActiveRecord::Migration[8.1]
  def change
    add_column :ml_claims, :return_invoice_watch_at, :datetime
  end
end
