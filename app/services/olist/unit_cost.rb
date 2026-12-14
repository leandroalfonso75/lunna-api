# Custo unitário de um produto, vindo do Olist ERP (Tiny), ligado ao anúncio pelo SKU.
# Ordem: custo PEPS (entradas do Controle de Estoque) → custo cadastrado no produto →
# custo médio do produto → custo da última entrada com preço (produto sem saldo em camadas). Sem nenhum deles, o produto fica "sem custo".
module Olist
  class UnitCost
    Result = Struct.new(:value, :source, keyword_init: true)

    # => { "SKU" => Result } só para SKUs com custo conhecido no Olist.
    # account (14/12/2026): conta com custo e estoque no Lunna usa o custo PEPS dos lançamentos do Lunna primeiro; o que
    # não tiver cadastro no Lunna ainda usa o do ERP, se houver. Sem conta (ou conta no modo ERP): como sempre.
    def self.for_skus(company, skus, account: nil)
      skus = skus.compact_blank.uniq
      return {} if skus.empty?

      if account&.lunna_stock?
        lunna = lunna_costs(company, skus)
        rest = skus - lunna.keys
        return lunna if rest.empty?

        return erp_costs(company, rest).merge(lunna)
      end

      erp_costs(company, skus)
    end

    # Produtos do Lunna: custo do produto (ou da variação, pelo SKU dela); kit = soma dos componentes × quantidade.
    def self.lunna_costs(company, skus)
      result = {}
      products = company.catalog_products.where(source: "lunna").to_a
      by_sku = {}
      products.each do |p|
        by_sku[p.sku] ||= p.cost_price&.to_f if p.sku.present? && p.kind != "kit"
        p.variations.each { |v| by_sku[v["sku"]] ||= (v["cost"].presence || p.cost_price)&.to_f if v["sku"].present? && !v["kit"] }
      end
      skus.each do |sku|
        p = products.find { |x| x.sku == sku }
        value = if p&.kind == "kit" && !p.kit_with_variations
                  comps = p.kit_components
                  costs = comps.map { |c| by_sku[c["sku"]].to_f * c["quantity"].to_f }
                  comps.any? && comps.all? { |c| by_sku[c["sku"]].to_f.positive? } ? costs.sum : nil
                else
                  by_sku[sku]
                end
        result[sku] = Result.new(value: value.round(4), source: "lunna") if value.to_f.positive?
      end
      result
    end

    def self.erp_costs(company, skus)
      products = OlistProduct.where(company_id: company.id, sku: skus).where.not(status: "E").where.not(variation_kind: "P")
        .order(Arel.sql("olist_updated_at DESC NULLS LAST")).to_a
      kits = Olist::KitResolver.for_kits(company, products)

      products.each_with_object({}) do |product, result|
        next if result.key?(product.sku)

        cost = product.kind == "K" ? kit_cost(kits[product.olist_id]) : cost_of(product)
        result[product.sku] = cost if cost
      end
    end

    # Kit: soma do custo dos componentes (vazio se algum componente não tem custo).
    def self.kit_cost(resolved)
      resolved&.unit_cost ? Result.new(value: resolved.unit_cost, source: "kit") : nil
    end

    def self.cost_of(product)
      if product.fifo_unit_cost.to_f.positive?
        Result.new(value: product.fifo_unit_cost, source: "peps")
      elsif product.cost_price.to_f.positive?
        Result.new(value: product.cost_price, source: "cadastro")
      elsif product.avg_cost_price.to_f.positive?
        Result.new(value: product.avg_cost_price, source: "custo_medio")
      elsif product.fifo_last_entry_cost.to_f.positive?
        Result.new(value: product.fifo_last_entry_cost, source: "ultima_entrada")
      end
    end
  end
end
