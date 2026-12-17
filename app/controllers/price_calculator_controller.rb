# Calculadora de Preços (menu Geral, 17/12/2026). Só leitura no Mercado Livre (tarifa, frete e categorias).
# GET  /api/price_calculator/context      → canais conectados (com imposto, despesas e margens de cada conta)
# GET  /api/price_calculator/search?q=    → anúncios e produtos para pré-preencher
# GET  /api/price_calculator/prefill?kind=&id= → dados do anúncio/produto (custo, categoria, peso, medidas)
# GET  /api/price_calculator/categories?q= → categorias prováveis (preditor do ML), com o caminho
# POST /api/price_calculator/quote        → preço sugerido e detalhamento por canal
class PriceCalculatorController < ApplicationController
  def context = render(json: calculator.context)
  def search = render(json: { results: calculator.search(params[:q]) })

  def prefill
    render json: calculator.load(kind: params[:kind], id: params[:id])
  rescue ActiveRecord::RecordNotFound
    render_errors([ "Anúncio ou produto não encontrado." ], status: :not_found)
  end

  def categories
    render json: { results: calculator.categories(params[:q]) }
  rescue Ml::Client::Error, Painel::PriceCalculator::Problem => e
    render_errors([ "Não consegui buscar as categorias: #{e.message.truncate(120)}" ], status: :unprocessable_entity)
  end

  def quote = render(json: calculator.quote(params))

  private

  def calculator = @calculator ||= Painel::PriceCalculator.new(Current.company)
end
