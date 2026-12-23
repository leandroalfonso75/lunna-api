# POST /auth/sign_up {company_name, document, phone, name, email, password, password_confirmation, cycle, accept_terms} → 201
# accept_terms (23/12/2026): obrigatório; o aceite fica em terms_acceptances (data, versões, usuário, IP, navegador).
# {token, user, company, subscription, ml_accounts: []}
#
# "Criar conta" da tela de login: cria Company (com CPF/CNPJ e telefone) + usuário principal (administrador da conta)
# + assinatura em teste grátis (dias do plano) no ciclo escolhido (monthly/annual) + Session, numa única transação.
# Fechado (422) enquanto o administrador do Lunna não definir os preços do plano. O pagamento (Asaas) entra na etapa 4.
module Auth
  class RegistrationsController < ApplicationController
    skip_before_action :authenticate!

    rate_limit to: 5, within: 1.hour,
      with: -> { render_errors([ "Muitas tentativas. Tente de novo em instantes." ], status: :too_many_requests) }

    def create
      plan = Plan.current
      unless plan&.open_for_signup?
        return render_errors([ "O cadastro de novas contas ainda não está aberto." ], status: :unprocessable_content)
      end

      if sign_up_params[:password] != sign_up_params[:password_confirmation]
        return render_errors([ "A confirmação da senha não confere." ], status: :unprocessable_content)
      end

      unless ActiveModel::Type::Boolean.new.cast(sign_up_params[:accept_terms]) == true
        return render_errors([ "Para criar a conta, leia e aceite o Contrato de assinatura e a Política de Privacidade." ], status: :unprocessable_content)
      end

      missing = { document: "CPF ou CNPJ", phone: "telefone" }.reject { |key, _| sign_up_params[key].present? }.values
      return render_errors([ "Informe #{missing.join(' e ')}." ], status: :unprocessable_content) if missing.any?

      cycle = Subscription::CYCLES.include?(sign_up_params[:cycle]) ? sign_up_params[:cycle] : "monthly"
      company = user = token = nil

      ActiveRecord::Base.transaction do
        company = Company.create!(name: sign_up_params[:company_name], document: sign_up_params[:document].presence,
                                  phone: sign_up_params[:phone].presence)
        user = company.users.create!(name: sign_up_params[:name], email: sign_up_params[:email],
                                     password: sign_up_params[:password], role: "admin")
        company.update!(owner: user)
        TermsAcceptance.create!(company: company, user: user, email: user.email, accepted_at: Time.current,
                                terms_version: TermsAcceptance::TERMS_VERSION, privacy_version: TermsAcceptance::PRIVACY_VERSION,
                                ip: request.remote_ip, user_agent: request.user_agent.to_s.first(300))
        company.create_subscription!(plan: plan, cycle: cycle, status: "trialing", price: plan.price_for(cycle),
                                     trial_ends_at: plan.trial_days.days.from_now)
        # créditos para imagens com IA no teste grátis (22/12/2026): mensal 5, anual 20 (Painel do Lunna)
        settings = PlatformSetting.current
        trial = cycle == "annual" ? settings.credit_trial_annual : settings.credit_trial_monthly
        Credits::Ledger.grant!(company, trial, source: "teste", reference: "teste", description: "Teste grátis: #{trial} créditos")
        _session, token = Session.start!(user, request)
      end

      render json: {
        token: token,
        user: user_payload(user),
        company: company_payload(company),
        subscription: subscription_payload(company),
        ml_accounts: []
      }, status: :created
    end

    private

    def sign_up_params
      params.permit(:company_name, :document, :phone, :name, :email, :password, :password_confirmation, :cycle, :accept_terms)
    end
  end
end
