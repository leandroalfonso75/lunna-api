# Créditos para imagens com IA (22/12/2026): antes de começar uma geração, a empresa precisa ter ao menos 1 crédito
# (ou não pagar por imagens). Durante a geração, cada imagem gasta o seu (Credits::Ledger), e ela para quando acabam.
module ImageCredits
  extend ActiveSupport::Concern

  private

  def image_credits?
    company = Current.company
    Credits::Ledger.free?(company) || Credits::Ledger.balance(company).positive?
  end

  def render_no_image_credits
    render json: { errors: [ "Sem créditos para imagens com IA. Compre créditos em Conta › Créditos para imagens com IA." ], code: "no_image_credits" },
           status: :payment_required
  end
end
