require "rails_helper"

# Geração de fotos que parou sem aviso (serviço de tarefas caiu por falta de memória, 11/12/2026): a tela não fica
# "gerando" para sempre.
RSpec.describe "Fotos do Criar Produto com IA: geração parada", type: :request do
  let(:view) { ->(job, now = Time.current) { CatalogProductsController.images_job_view(job, now: now) } }

  it "sem sinal de vida há mais de 12 minutos vira 'parou; tente de novo'" do
    old = { "state" => "running", "started_at" => 20.minutes.ago.iso8601, "beat_at" => 15.minutes.ago.iso8601, "done" => 0 }
    expect(view.(old)).to include("state" => "failed", "message" => "A geração das fotos parou; tente de novo.", "stale" => true)
  end

  it "com progresso recente segue em andamento (mesmo começada há muito tempo)" do
    alive = { "state" => "running", "started_at" => 40.minutes.ago.iso8601, "beat_at" => 2.minutes.ago.iso8601 }
    expect(view.(alive)["state"]).to eq("running")
    expect(view.({ "state" => "queued", "started_at" => 1.minute.ago.iso8601 })["state"]).to eq("queued")
    expect(view.({ "state" => "done" })["state"]).to eq("done")
  end
end
