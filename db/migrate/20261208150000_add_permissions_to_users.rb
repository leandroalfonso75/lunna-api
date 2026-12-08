# Permissões por seção (Permissions). Os membros que já existem continuam como estavam: veem todas as seções e não
# alteram nada (até 08/12/2026 toda alteração era só de administrador); o administrador da conta passa a escolher o
# nível de cada um em Configurações › Usuários.
class AddPermissionsToUsers < ActiveRecord::Migration[8.1]
  SECTIONS = %w[visao_geral produtos estoque anuncios vendas reclamacoes perguntas mensagens ads promocoes curva_abc financeiro radar].freeze

  def up
    add_column :users, :permissions, :jsonb, null: false, default: {}
    view_all = SECTIONS.index_with { "view" }.merge("vendas_cpf" => false)
    execute "UPDATE users SET permissions = #{connection.quote(view_all.to_json)}::jsonb WHERE role <> 'admin'"
  end

  def down
    remove_column :users, :permissions
  end
end
