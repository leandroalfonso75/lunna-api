# GET /auth/plan (público): o plano para a página "Criar conta" (preços, dias de teste e se o cadastro está aberto).
module Auth
  class PlansController < ApplicationController
    skip_before_action :authenticate!

    def show
      render json: { plan: plan_payload(Plan.current) }
    end
  end
end
