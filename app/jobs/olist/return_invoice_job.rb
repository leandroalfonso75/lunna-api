# Emite uma nota de devolução no Olist (ver Olist::ReturnInvoice), fora da requisição: a SEFAZ pode levar alguns segundos.
module Olist
  class ReturnInvoiceJob < ApplicationJob
    queue_as :claims

    def perform(emission_id)
      emission = ReturnInvoiceEmission.find_by(id: emission_id)
      return unless emission&.status == "processando"

      Olist::ReturnInvoice.new(emission.ml_account, user: emission.user).run(emission)
    end
  end
end
