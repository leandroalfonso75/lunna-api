# Administradores do Lunna (painel /admin: clientes, assinaturas e preços dos planos).
#   bin/rails "platform:admin[email]"         → dá acesso ao painel
#   bin/rails "platform:remove_admin[email]"  → tira o acesso
namespace :platform do
  desc "Dá acesso ao painel do administrador do Lunna"
  task :admin, [ :email ] => :environment do |_, args|
    user = User.find_by!(email: args[:email].to_s.strip.downcase)
    user.update!(platform_admin: true)
    puts "#{user.name} agora é administrador do Lunna."
  end

  desc "Tira o acesso ao painel do administrador do Lunna"
  task :remove_admin, [ :email ] => :environment do |_, args|
    user = User.find_by!(email: args[:email].to_s.strip.downcase)
    user.update!(platform_admin: false)
    puts "#{user.name} não é mais administrador do Lunna."
  end
end
