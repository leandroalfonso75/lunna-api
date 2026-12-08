class User < ApplicationRecord
  ROLES = %w[admin member].freeze

  belongs_to :company
  has_many :sessions

  has_secure_password

  normalizes :email, with: ->(e) { e.strip.downcase }

  validates :name, presence: true
  validates :email, presence: true, uniqueness: true, format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :role, inclusion: { in: ROLES }
  # Senha forte (08/12/2026): 8+ caracteres com minúscula, maiúscula, número e caractere especial.
  PASSWORD_RULE = /\A(?=.*[a-z])(?=.*[A-Z])(?=.*\d)(?=.*[^A-Za-z0-9]).{8,}\z/
  PASSWORD_MESSAGE = "precisa ter pelo menos 8 caracteres, com letra maiúscula, letra minúscula, número e caractere especial"

  validates :password, format: { with: PASSWORD_RULE, message: PASSWORD_MESSAGE }, allow_nil: true
  validate :permissions_shape

  before_validation { self.permissions = Permissions.normalize(permissions) unless admin? }

  def admin?
    role == "admin"
  end

  # Permissões valendo (administrador: tudo). Ver Permissions.
  def effective_permissions
    admin? ? Permissions.full : Permissions.normalize(permissions)
  end

  # level: "view" ou "edit"
  def allows?(section, level)
    granted = effective_permissions[section]
    level == "view" ? %w[view edit].include?(granted) : granted == "edit"
  end

  def can_view_full_doc? = effective_permissions["vendas_cpf"] == true

  private

  def permissions_shape
    errors.add(:permissions, "inválidas") unless permissions.is_a?(Hash)
  end
end
