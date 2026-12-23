# Planos do Lunna (23/12/2026: Início, Crescimento e Escala).
# GET   /api/admin/plans       → todos os planos
# PATCH /api/admin/plans/:id   {name, monthly_price, annual_price, trial_days, sales_limit, text_limit, trial_text_limit,
#                               implementation_fee, founder_annual_price, active}
# GET/PATCH /api/admin/plan    → o primeiro plano (o do Criar conta), como antes
# Mudar o preço vale para as próximas assinaturas; as existentes mantêm o preço contratado (subscriptions.price).
module Admin
  class PlansController < BaseController
    FIELDS = %i[name monthly_price annual_price trial_days sales_limit text_limit trial_text_limit ml_accounts_limit implementation_fee founder_annual_price active].freeze

    def index
      render json: { plans: Plan.ordered.map { |p| admin_plan(p) } }
    end

    def show
      render json: { plan: plan_payload(Plan.current) }
    end

    def update
      plan = params[:id].present? ? Plan.find(params[:id]) : Plan.current
      plan.update!(params.permit(*FIELDS))
      render json: params[:id].present? ? { plans: Plan.ordered.map { |p| admin_plan(p) } } : { plan: plan_payload(plan) }
    rescue ActiveRecord::RecordInvalid => e
      render_errors(e.record.errors.full_messages, status: :unprocessable_content)
    end

    private

    def admin_plan(p)
      p.attributes.slice("id", "key", "name", "active", "trial_days", "sales_limit", "text_limit", "trial_text_limit", "ml_accounts_limit")
       .merge(monthly_price: p.monthly_price&.to_f, annual_price: p.annual_price&.to_f, implementation_fee: p.implementation_fee&.to_f,
              founder_annual_price: p.founder_annual_price&.to_f, subscriptions: p.subscriptions.count)
    end
  end
end
