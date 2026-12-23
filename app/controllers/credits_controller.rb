# Créditos para imagens com IA da empresa (22/12/2026).
#   GET  /api/credits                        → saldo, próximos vencimentos, pacotes, compras recentes e extrato
#   POST /api/credits/purchases (admin)      → compra um pacote { credits, billing_type: PIX|CREDIT_CARD, document? }
#   POST /api/credits/purchases/:id/refresh  → relê a cobrança no Asaas ("Já paguei")
class CreditsController < ApplicationController
  before_action :require_admin!, only: [ :purchase ]

  def show
    render json: payload
  end

  def purchase
    bought = Credits::Purchase.new(Current.company, user: Current.user)
                              .create(credits: params[:credits], billing_type: params[:billing_type], document: params[:document])
    render json: payload.merge(purchase: purchase_json(bought)), status: :created
  rescue Credits::Purchase::Error, ActiveRecord::RecordInvalid => e
    render_errors([ e.message ], status: :unprocessable_content)
  end

  def refresh
    bought = Current.company.credit_purchases.find(params[:id])
    Credits::Purchase.new(Current.company).refresh!(bought) if bought.status == "pendente"
    render json: payload.merge(purchase: purchase_json(bought.reload))
  rescue Credits::Purchase::Error => e
    render_errors([ e.message ], status: :unprocessable_content)
  end

  private

  def payload
    company = Current.company
    settings = PlatformSetting.current
    Credits::Ledger.summary(company).merge(
      packages: Credits::Purchase.packages, validity_months: settings.credit_validity_months,
      monthly: settings.credit_monthly, annual: settings.credit_annual, has_document: company.document.present? || company.subscription&.provider_customer_id.present?,
      purchases: company.credit_purchases.order(created_at: :desc).limit(10).map { |p| purchase_json(p, full: false) },
      entries: company.credit_entries.order(created_at: :desc, id: :desc).limit(100)
                      .map { |e| { id: e.id, kind: e.kind, credits: e.credits, description: e.description, at: e.created_at } }
    )
  end

  def purchase_json(p, full: true)
    base = { id: p.id, credits: p.credits, amount: p.amount.to_f, billing_type: p.billing_type, status: p.status, created_at: p.created_at,
             paid_at: p.paid_at, invoice_url: p.invoice_url }
    return base unless full && p.status == "pendente" # o QR Code só enquanto aguarda o pagamento

    base.merge(pix_payload: p.pix_payload, pix_image: p.pix_image, pix_expires_at: p.pix_expires_at)
  end
end
