# Permissões por seção do menu (08/12/2026). Cada usuário que não é administrador tem, por seção, um nível:
# "none" (não vê), "view" (só vê) ou "edit" (vê e altera). Administrador sempre tem tudo.
# Extra: "vendas_cpf" (true/false) libera ver o CPF/CNPJ inteiro do comprador em Vendas.
#
# A API aplica a regra em todo pedido logado (SectionAuthorization): cada controller pertence a uma ou mais seções;
# leitura (GET) exige "view" em alguma delas, alteração (POST/PATCH/DELETE) exige "edit". Controller que não está aqui
# nem em OPEN é negado a quem não é administrador (falha fechada). Configurações seguem só de administrador.
module Permissions
  LEVELS = %w[none view edit].freeze

  SECTIONS = {
    "visao_geral" => "Visão geral",
    "produtos" => "Produtos",
    "estoque" => "Estoque",
    "anuncios" => "Anúncios",
    "vendas" => "Vendas",
    "reclamacoes" => "Reclamações",
    "perguntas" => "Perguntas",
    "mensagens" => "Mensagens",
    "ads" => "Ads",
    "promocoes" => "Promoções",
    "curva_abc" => "Curva ABC",
    "financeiro" => "Financeiro",
    "calculadora" => "Calculadora de Preços",
    "radar" => "Radar Mercado Livre"
  }.freeze

  FLAGS = { "vendas_cpf" => "Ver CPF/CNPJ completo do comprador em Vendas" }.freeze

  # controller => seções que dão acesso (a primeira é a "dona"; as outras são telas que também usam esses dados).
  CONTROLLER_SECTIONS = {
    "abc" => %w[curva_abc],
    "ads" => %w[ads],
    "ai_plans" => %w[curva_abc anuncios],
    "catalog_products" => %w[produtos],
    "catalog_publications" => %w[produtos],
    "claims" => %w[reclamacoes],
    "finance" => %w[financeiro],
    "finance_entries" => %w[financeiro],
    "fixed_expenses" => %w[financeiro],
    "item_edits" => %w[anuncios curva_abc],
    "items" => %w[anuncios curva_abc],
    "photo_jobs" => %w[anuncios curva_abc],
    "item_replications" => %w[anuncios],
    "promotions" => %w[promocoes],
    "messages" => %w[mensagens],
    "olist" => %w[produtos],
    "olist_products" => %w[produtos],
    "questions" => %w[perguntas],
    "radar_collections" => %w[radar],
    "radar_searches" => %w[radar],
    "sales" => %w[vendas],
    "erp_invoices" => %w[vendas],
    "content_declarations" => %w[vendas],
    "shipping_labels" => %w[vendas],
    "price_calculator" => %w[calculadora],
    "stock_syncs" => %w[estoque anuncios],
    "stock" => %w[estoque],
    "full_plans" => %w[estoque anuncios], # "Montar envio Full" (só leitura; POST por levar a lista de anúncios)
    "full_inbounds" => %w[estoque anuncios] # envios ao Full a caminho (registrar/fechar exige "edit")
  }.freeze

  # Leitura também liberada para estas seções (a Visão geral mostra o resumo das Promoções).
  READ_ALSO = { "promotions" => %w[visao_geral] }.freeze

  # Abertos a qualquer usuário logado: dados comuns a todas as telas. Alterações neles já são só de administrador.
  OPEN = %w[me sessions company users ml_accounts shopee_shops erp attention painel sync subscription credits].freeze

  # Pedidos que só pedem ao ML/ERP a atualização de um registro (já eram liberados a membros): bastam "view".
  # Todo o resto que altera algo, inclusive pedir sugestão à IA (gasta crédito), exige "edit".
  VIEW_WRITES = { "claims" => %w[refresh], "olist" => %w[sync], "full_plans" => %w[create sheet search], "full_inbounds" => %w[refresh parse], "price_calculator" => %w[quote] }.freeze

  def self.full = SECTIONS.keys.index_with { "edit" }.merge("vendas_cpf" => true)

  # Permissões de um usuário novo quando o administrador não escolhe nada: só ver tudo.
  def self.default = SECTIONS.keys.index_with { "view" }.merge("vendas_cpf" => false)

  # :open, :denied ou a lista de seções que dão acesso a este controller/ação.
  def self.sections_for(controller, action, write:)
    return :open if OPEN.include?(controller)

    sections = CONTROLLER_SECTIONS[controller]
    return :denied if sections.nil?

    write ? sections : sections + READ_ALSO.fetch(controller, [])
  end

  def self.needs_edit?(controller, action, write:)
    write && !VIEW_WRITES.fetch(controller, []).include?(action)
  end

  # Limpa o que veio da tela: só seções e níveis conhecidos; o que faltar vira "none".
  def self.normalize(raw)
    raw = raw.to_h.stringify_keys
    SECTIONS.keys.index_with { |key| LEVELS.include?(raw[key].to_s) ? raw[key].to_s : "none" }
      .merge("vendas_cpf" => ActiveModel::Type::Boolean.new.cast(raw["vendas_cpf"]) || false)
  end
end
