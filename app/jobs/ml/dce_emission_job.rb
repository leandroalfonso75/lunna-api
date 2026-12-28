# Emite a DC-e de um envio e acompanha até o Mercado Livre confirmar (Ml::Dce.process!): relê a cada 20 s, até 10 min.
module Ml
  class DceEmissionJob < ApplicationJob
    queue_as :default

    def perform(emission_id)
      emission = MlDceEmission.find_by(id: emission_id)
      return unless emission

      Ml::Dce.process!(emission)
      self.class.set(wait: Ml::Dce::POLL_EVERY).perform_later(emission.id) if emission.reload.status == "processando"
    end
  end
end
