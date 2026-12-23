# Todo dia 1º: confere as vendas do mês que fechou contra o limite do plano (Billing::SalesLimitCheck; só avisa).
module Billing
  class SalesLimitJob < ApplicationJob
    queue_as :default

    def perform = SalesLimitCheck.call
  end
end
