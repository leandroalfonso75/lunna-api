# Aplica as permissões por seção (Permissions) a todo pedido logado. Administrador passa direto.
module SectionAuthorization
  extend ActiveSupport::Concern

  included do
    before_action :authorize_section!
  end

  private

  def authorize_section!
    user = Current.user
    return if user.nil? || user.admin? # rotas públicas (sem login) e administradores
    return if self.class.module_parent == Admin # painel do administrador do Lunna tem a própria trava

    write = !request.get? && !request.head?
    sections = Permissions.sections_for(controller_name, action_name, write: write)
    return if sections == :open

    level = Permissions.needs_edit?(controller_name, action_name, write: write) ? "edit" : "view"
    return if sections != :denied && sections.any? { |section| user.allows?(section, level) }

    label = sections == :denied ? "esta área" : Permissions::SECTIONS.fetch(sections.first)
    message = level == "edit" ? "Sem permissão para alterar #{label}." : "Sem permissão para ver #{label}."
    render_errors([ message ], status: :forbidden)
  end
end
