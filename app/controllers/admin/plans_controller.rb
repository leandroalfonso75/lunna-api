# GET   /api/admin/plan → o plano (preços mensal e anual, dias de teste)
# PATCH /api/admin/plan {monthly_price, annual_price, trial_days, name}
# Mudar o preço vale para as próximas assinaturas; as existentes mantêm o preço contratado (subscriptions.price).
module Admin
  class PlansController < BaseController
    def show
      render json: { plan: plan_payload(Plan.current) }
    end

    def update
      plan = Plan.current
      plan.update!(params.permit(:name, :monthly_price, :annual_price, :trial_days))
      render json: { plan: plan_payload(plan) }
    end
  end
end
