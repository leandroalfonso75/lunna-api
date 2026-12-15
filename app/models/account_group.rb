# "Todas as contas" (15/12/2026, menu por conta): as seções gerais (Visão geral, Estoque, Financeiro) somam as contas de
# canal de venda da empresa. Faz o papel de uma MlAccount nas consultas só de leitura: `id` é a lista de ids (o
# `where(ml_account_id: ids)` do Active Record e o `IN (:account_id)` das consultas em SQL aceitam a lista), cada
# associação vira a consulta das contas juntas e as datas de sincronização pegam a mais antiga (a soma só está tão
# atual quanto a conta mais atrasada). Nunca grava: quem precisa de uma conta (ações, ML) recusa o grupo.
class AccountGroup
  ALL = "all".freeze

  attr_reader :company, :accounts

  def initialize(company, accounts = nil)
    @company = company
    @accounts = (accounts || company.ml_accounts.order(:nickname)).to_a
  end

  def self.all?(param) = param.to_s == ALL

  def group? = true
  def id = @accounts.map(&:id)
  def ids = id
  def company_id = @company.id
  def nickname = "Todas as contas"
  def seller_id = nil
  def status = @accounts.all? { |a| a.status == "active" } ? "active" : "reauth_required"
  def last_error = @accounts.filter_map(&:last_error).first
  def lunna_stock? = @accounts.any?(&:lunna_stock?)
  def cost_source = @accounts.map(&:cost_source).uniq.one? ? @accounts.first&.cost_source : "misto"
  # nas somas, cada venda usa o imposto da conta dela (tax_pct_by_account); o resto, o padrão da empresa
  def settings_company = @company
  def tax_pct_by_account = @accounts.to_h { |a| [ a.id, a.setting(:tax_pct).to_f ] }
  def to_param = ALL

  # associações has_many da conta → a mesma consulta com todas as contas
  MlAccount.reflect_on_all_associations(:has_many).each do |assoc|
    define_method(assoc.name) { assoc.klass.where(assoc.foreign_key => id) }
  end

  # datas "sincronizado em" e afins: a mais antiga entre as contas (nil se alguma nunca sincronizou)
  MlAccount.column_names.select { |c| c.end_with?("_synced_at", "_at") && c != "created_at" }.each do |col|
    define_method(col) do
      values = @accounts.map { |a| a.public_send(col) }
      values.any?(&:nil?) ? nil : values.min
    end
  end

  def access_token = raise(ArgumentError, "Escolha uma conta para esta ação.")
  def ==(other) = other.is_a?(AccountGroup) && other.id == id
end
