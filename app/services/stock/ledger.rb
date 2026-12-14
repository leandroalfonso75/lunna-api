# Qual razão de estoque vale para um produto vendido/anunciado por uma conta (14/12/2026, decisão do dono):
# - "Controle de estoque único" no produto: todas as contas usam a origem dele — Lunna (um razão só, sem conta) ou ERP;
# - senão, cada conta cuida do seu: conta no modo Lunna usa o razão dela (produto + conta); conta no modo ERP, o ERP.
# Devolve o id da conta do razão do Lunna, nil (razão único do produto) ou :erp.
module Stock
  module Ledger
    module_function

    def for(product, account)
      if product.stock_unified
        return product.stock_unified_source == "lunna" ? nil : :erp
      end
      account&.lunna_stock? ? account.id : :erp
    end

    def movements(product, key, ledger) = product.stock_movements.for_slot(key).where(ml_account_id: ledger)

    def fifo(product, key, ledger) = Stock::Fifo.call(movements(product, key, ledger).to_a)

    # razões que o produto tem/pode ter: o único (nil) ou um por conta no modo Lunna
    def ledgers(product)
      return [ nil ] if product.stock_unified && product.stock_unified_source == "lunna"
      return [] if product.stock_unified

      product.company.ml_accounts.where(cost_source: "lunna").order(:nickname).map(&:id)
    end
  end
end
