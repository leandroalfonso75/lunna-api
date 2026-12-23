# Painel do Lunna › Créditos para imagens com IA (22/12/2026).
#   GET   /api/admin/credits                    → regras (pacotes, bônus, teste, validade) e, por empresa: saldo, se é sem
#                                                cobrança, créditos vendidos (R$) e o custo das imagens na OpenRouter (US$)
#   PATCH /api/admin/credits                    → regras { packages: [{credits, price}], monthly, annual, trial_monthly,
#                                                trial_annual, validity_months }
#   PATCH /api/admin/credits/companies/:id      → { images_free } "Imagens sem cobrança de créditos"
#   POST  /api/admin/credits/companies/:id/grant → { credits, note } cortesia (um lote que vence na validade)
module Admin
  class CreditsController < BaseController
    def show
      render json: payload
    end

    def update
      s = PlatformSetting.current
      attrs = {}
      { monthly: :credit_monthly, annual: :credit_annual, trial_monthly: :credit_trial_monthly, trial_annual: :credit_trial_annual,
        validity_months: :credit_validity_months }.each { |k, col| attrs[col] = [ params[k].to_i, 0 ].max if params.key?(k) }
      attrs[:credit_validity_months] = [ attrs[:credit_validity_months], 1 ].max if attrs.key?(:credit_validity_months)
      if params.key?(:packages)
        list = Array(params[:packages]).map { |p| { "credits" => p[:credits].to_i, "price" => p[:price].to_f.round(2) } }
                                        .select { |p| p["credits"].positive? && p["price"] >= 5 }.uniq { |p| p["credits"] }.sort_by { |p| p["credits"] }
        return render_errors([ "Informe ao menos um pacote, com preço de R$ 5,00 ou mais (o mínimo do Asaas)." ], status: :unprocessable_content) if list.empty?

        attrs[:credit_packages] = list
      end
      s.update!(attrs)
      render json: payload
    end

    def update_company
      company = Company.find(params[:id])
      company.update!(images_free: ActiveModel::Type::Boolean.new.cast(params[:images_free]) == true)
      render json: payload
    end

    def grant
      company = Company.find(params[:id])
      credits = params[:credits].to_i
      return render_errors([ "Informe quantos créditos dar." ], status: :unprocessable_content) unless credits.positive?

      note = params[:note].to_s.strip.first(200).presence
      Credits::Ledger.grant!(company, credits, source: "cortesia", user: Current.user, note: note,
                                               description: "Cortesia do Lunna: #{credits} créditos#{note ? " (#{note})" : ''}")
      render json: payload
    end

    private

    def payload
      s = PlatformSetting.current
      month = Time.current.in_time_zone("America/Sao_Paulo").beginning_of_month
      balances = CreditLot.usable.group(:company_id).sum(:remaining)
      sold = CreditPurchase.where(status: "paga").group(:company_id).sum(:amount)
      sold_month = CreditPurchase.where(status: "paga", paid_at: month..).group(:company_id).sum(:amount)
      used_month = CreditEntry.where(created_at: month..).where(kind: %w[uso devolucao]).group(:company_id).sum(:credits)
      cost_month = CatalogImageGeneration.where(created_at: month.., purpose: "cena").group(:company_id).sum(:cost_usd)
      MlGeneratedPhoto.joins(ml_photo_job: :ml_account).where(created_at: month..).group("ml_accounts.company_id").sum(:cost_usd)
                      .each { |id, v| cost_month[id] = cost_month[id].to_f + v.to_f }
      {
        settings: { packages: Credits::Purchase.packages, monthly: s.credit_monthly, annual: s.credit_annual,
                    trial_monthly: s.credit_trial_monthly, trial_annual: s.credit_trial_annual, validity_months: s.credit_validity_months },
        usd_brl: Fx::UsdBrl.rate,
        companies: Company.includes(:subscription).order(:name).map do |c|
          { id: c.id, name: c.name, subscription: c.subscription&.status, images_free: c.images_free, balance: balances[c.id].to_i,
            sold_brl: sold[c.id].to_f, sold_month_brl: sold_month[c.id].to_f, used_month: -used_month[c.id].to_i,
            cost_month_usd: cost_month[c.id].to_f.round(4) }
        end
      }
    end
  end
end
