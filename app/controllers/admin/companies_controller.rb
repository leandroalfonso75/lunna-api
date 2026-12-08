# Clientes do Lunna (empresas), para o administrador do Lunna.
#   GET   /api/admin/companies?q=&status=        → lista (nome, CPF/CNPJ, usuário principal, assinatura, bloqueio)
#   GET   /api/admin/companies/:id               → detalhe com os usuários da empresa
#   PATCH /api/admin/companies/:id               → dados do cliente (name, document, phone), bloqueio
#                                                  (blocked, blocked_reason) e assinatura (status, cycle, trial_ends_at, notes)
#   POST  /api/admin/companies/:id/owner_password {password} → nova senha do usuário principal (derruba as sessões dele)
#   DELETE /api/admin/companies/:id {password, confirm_name} → exclui a conta do cliente e todos os dados (senha do
#                                                  administrador do Lunna + nome exato; Accounts::DeleteCompany)
# Senhas nunca são mostradas (só o digest fica no banco): o administrador do Lunna só define uma nova.
module Admin
  class CompaniesController < BaseController
    before_action :set_company, only: [ :show, :update, :owner_password, :destroy ]

    def index
      companies = Company.includes(:subscription, :owner).order(created_at: :desc)
      if params[:q].present?
        term = "%#{Company.sanitize_sql_like(params[:q].strip)}%"
        digits = DocumentNumber.digits(params[:q])
        owner_ids = User.where("email ILIKE ? OR name ILIKE ?", term, term).select(:company_id)
        companies = companies.where("companies.name ILIKE ?", term).or(companies.where(id: owner_ids))
        companies = companies.or(Company.where(document: digits)) if digits.size >= 11
      end
      companies = companies.joins(:subscription).where(subscriptions: { status: params[:status] }) if params[:status].present?

      render json: { companies: companies.limit(500).map { |company| admin_company_payload(company) }, summary: summary }
    end

    def show
      render json: {
        company: admin_company_payload(@company).merge(
          users: @company.users.order(:created_at).map do |user|
            { id: user.id, name: user.name, email: user.email, role: user.role, owner: user.id == @company.owner_user_id,
              created_at: user.created_at }
          end
        )
      }
    end

    def update
      Company.transaction do
        @company.assign_attributes(params.permit(:name, :document, :phone))
        apply_block
        @company.save!
        update_subscription
      end
      render json: { company: admin_company_payload(@company.reload) }
    rescue Asaas::Error => e
      render_errors([ "Não foi possível cancelar a cobrança no Asaas: #{e.message}" ], status: :unprocessable_content)
    end

    def owner_password
      owner = @company.owner
      return render_errors([ "Empresa sem usuário principal." ], status: :unprocessable_content) if owner.nil?

      owner.update!(password: params[:password].to_s)
      owner.sessions.destroy_all
      head :no_content
    end

    def destroy
      Accounts::DeleteCompany.by_platform_admin(@company, admin: Current.user, password: params[:password], confirm_name: params[:confirm_name])
      head :no_content
    rescue Accounts::DeleteCompany::NotAllowed => e
      render_errors([ e.message ], status: :unprocessable_content)
    end

    private

    def set_company
      @company = Company.find(params[:id])
    end

    def apply_block
      return unless params.key?(:blocked)

      if ActiveModel::Type::Boolean.new.cast(params[:blocked])
        @company.blocked_at ||= Time.current
        @company.blocked_reason = params[:blocked_reason].presence
      else
        @company.blocked_at = nil
        @company.blocked_reason = nil
      end
    end

    def update_subscription
      attrs = params.fetch(:subscription, {}).permit(:status, :cycle, :trial_ends_at, :notes)
      return if attrs.empty?

      subscription = @company.subscription || @company.build_subscription(plan: Plan.current)
      subscription.assign_attributes(attrs)
      subscription.canceled_at = subscription.status == "canceled" ? (subscription.canceled_at || Time.current) : nil
      # Cancelar ou dar cortesia encerra a cobrança no Asaas.
      Billing::Cancel.call(subscription) if %w[canceled courtesy].include?(subscription.status)
      subscription.save!
    end

    def summary
      counts = Subscription.group(:status).count
      { total: Company.count, blocked: Company.where.not(blocked_at: nil).count, by_status: counts }
    end
  end
end
