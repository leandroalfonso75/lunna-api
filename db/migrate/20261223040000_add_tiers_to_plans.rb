# Planos Início, Crescimento e Escala (23/12/2026, decisão do dono): mesmas funções, muda o volume. Cada plano tem o
# limite de vendas por mês (só avisa, contrato 3.3), o limite de gerações de texto por IA por mês (aviso em 80%,
# bloqueio em 100%), o do teste grátis, a implantação (cobrança avulsa no mensal) e o preço de fundador (anual, só no
# 1º ano). Tudo editável no Painel do Lunna; contas de cortesia não têm limite.
class AddTiersToPlans < ActiveRecord::Migration[8.1]
  TIERS = [
    { key: "inicio", name: "Início", position: 1, monthly_price: 147, annual_price: 1470, founder_annual_price: 1176, sales_limit: 500, text_limit: 150 },
    { key: "crescimento", name: "Crescimento", position: 2, monthly_price: 297, annual_price: 2970, founder_annual_price: 2376, sales_limit: 2500, text_limit: 500 },
    { key: "escala", name: "Escala", position: 3, monthly_price: 497, annual_price: 4970, founder_annual_price: 3976, sales_limit: 10_000, text_limit: 1000 }
  ].freeze

  def up
    add_column :plans, :key, :string
    add_column :plans, :position, :integer, null: false, default: 0
    add_column :plans, :sales_limit, :integer
    add_column :plans, :text_limit, :integer
    add_column :plans, :trial_text_limit, :integer, null: false, default: 150
    add_column :plans, :implementation_fee, :decimal, precision: 10, scale: 2, null: false, default: 497
    add_column :plans, :founder_annual_price, :decimal, precision: 10, scale: 2
    add_index :plans, :key, unique: true, where: "key IS NOT NULL"

    add_column :subscriptions, :founder_until, :datetime
    add_column :subscriptions, :sales_last_month, :integer
    add_column :subscriptions, :sales_over_months, :integer, null: false, default: 0
    add_column :subscriptions, :sales_checked_month, :date
    add_column :subscriptions, :implementation_payment_id, :string
    add_column :subscriptions, :implementation_invoice_url, :string
    add_column :subscriptions, :implementation_status, :string

    # O plano que já existe vira o Início (as assinaturas atuais mantêm o preço que contrataram, subscriptions.price);
    # Crescimento e Escala são criados. Teste grátis passa a 15 dias.
    first = select_value("SELECT id FROM plans ORDER BY id LIMIT 1")
    TIERS.each do |t|
      cols = t.merge(active: true, trial_days: 15, trial_text_limit: 150, implementation_fee: 497)
      if t[:key] == "inicio" && first
        sets = cols.map { |k, v| "#{k} = #{connection.quote(v)}" }.join(", ")
        execute "UPDATE plans SET #{sets}, updated_at = NOW() WHERE id = #{first.to_i}"
      else
        names = (cols.keys + %i[created_at updated_at]).join(", ")
        values = (cols.values.map { |v| connection.quote(v) } + %w[NOW() NOW()]).join(", ")
        execute "INSERT INTO plans (#{names}) VALUES (#{values})"
      end
    end
  end

  def down
    execute "DELETE FROM plans WHERE key IN ('crescimento', 'escala')"
    remove_index :plans, :key
    %i[key position sales_limit text_limit trial_text_limit implementation_fee founder_annual_price].each { |c| remove_column :plans, c }
    %i[founder_until sales_last_month sales_over_months sales_checked_month implementation_payment_id implementation_invoice_url implementation_status].each { |c| remove_column :subscriptions, c }
  end
end
