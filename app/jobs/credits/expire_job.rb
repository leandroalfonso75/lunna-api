# Créditos para imagens com IA (22/12/2026): todo dia, os lotes vencidos com sobra saem do saldo (extrato: vencimento).
module Credits
  class ExpireJob < ApplicationJob
    queue_as :default

    def perform = Ledger.expire!
  end
end
