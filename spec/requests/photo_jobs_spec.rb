require "rails_helper"

RSpec.describe "Curva ABC > Fotos", type: :request do
  include ActiveJob::TestHelper

  let(:company) { create(:company, :with_ai) }
  let(:admin) { create(:user, :admin, company: company) }
  let(:member) { create(:user, company: company) }
  let(:account) { create(:ml_account, company: company) }
  let(:png) { "\x89PNG\r\n\x1A\nfake".b }
  let(:pictures) { [ { id: "111-MLB", secure_url: "https://http2.mlstatic.com/D_111.jpg" } ] }

  before do
    stub_request(:get, %r{\Ahttps://api\.mercadolibre\.com/items/MLB1\?})
      .to_return(status: 200, body: { id: "MLB1", pictures: pictures }.to_json)
  end

  describe "fidelidade ao produto (24/12/2026)" do
    let(:gen_body) { { choices: [ { message: { images: [ { image_url: { url: "data:image/png;base64,#{Base64.strict_encode64(png)}" } } ] } } ], usage: { cost: 0.14 } }.to_json }
    let(:job) { MlPhotoJob.create!(ml_account: account, item_id: "MLB1", count: 1, reference_urls: [ "https://http2.mlstatic.com/D_111.jpg", "https://http2.mlstatic.com/D_222.jpg" ], user: admin) }

    def verdict(ok) = { choices: [ { message: { content: { aprovada: ok, diferencas: ok ? [] : [ "difusor com outro formato" ], motivo: ok ? "igual" : "difusor diferente" }.to_json } } ], usage: { cost: 0.01 } }.to_json

    it "reprovada por infidelidade refaz com o motivo no pedido e entrega a fiel" do
      prompts = []
      stub_request(:post, "https://openrouter.ai/api/v1/chat/completions").with { |r| JSON.parse(r.body)["modalities"].present? }
        .to_return { |r| prompts << JSON.parse(r.body)["messages"][0]["content"][0]["text"]; { status: 200, body: gen_body } }
      checks = [ verdict(false), verdict(true) ]
      stub_request(:post, "https://openrouter.ai/api/v1/chat/completions").with { |r| JSON.parse(r.body)["modalities"].nil? }
        .to_return { |r| expect(JSON.parse(r.body)["messages"][0]["content"].size).to eq(4); { status: 200, body: checks.shift } }

      Ai::PhotoGenerator.call(job)

      photo = job.reload.generated.first
      expect(photo.attempts).to eq(2)
      expect(photo.cost_usd.to_f).to eq(0.3)
      expect(prompts.first).to start_with("REGRA Nº 1")
      expect(prompts.first).to include("LEMBRE-SE (regra nº 1)")
      expect(prompts.last).to include("A TENTATIVA ANTERIOR FOI REPROVADA porque o produto ficou diferente da foto real: difusor diferente")
    end

    it "texto impresso que a IA não acerta: usa o recorte da foto real sobre um cenário gerado" do
      job.update!(count: 2) # a 2ª imagem é uma cena (a 1ª seria fundo branco)
      job.photos.create!(kind: "gerada", position: 0, mime: "image/png", data: png)
      stub_request(:get, "https://http2.mlstatic.com/D_111.jpg").to_return(status: 200, body: "real")
      allow(Catalog::Images::Tools).to receive(:cutout).with("real").and_return("recorte")
      allow(Catalog::Images::Tools).to receive(:scene).with("recorte", png, base_y: 0.78, cx: 0.5).and_return("montada")
      stub_request(:post, "https://openrouter.ai/api/v1/chat/completions").with { |r| JSON.parse(r.body)["modalities"].present? }.to_return(status: 200, body: gen_body)
      texto = { choices: [ { message: { content: { aprovada: false, textos_iguais: false, motivo: "texto do motor errado" }.to_json } } ], usage: { cost: 0.01 } }.to_json
      natural = { choices: [ { message: { content: { natural: true, produto_igual: true, motivo: "apoiado na mesa" }.to_json } } ], usage: { cost: 0.01 } }.to_json
      spot = { choices: [ { message: { content: { apoio_y: 0.78, centro_x: 0.5 }.to_json } } ], usage: { cost: 0.01 } }.to_json
      answers = [ texto, spot, natural ]
      stub_request(:post, "https://openrouter.ai/api/v1/chat/completions").with { |r| JSON.parse(r.body)["modalities"].nil? }.to_return { { status: 200, body: answers.shift } }

      Ai::PhotoGenerator.call(job)

      photo = job.reload.generated.last
      expect(photo.data).to eq("montada")
      expect(photo.check).to include("recorte_real" => true)
      expect(photo.attempts).to eq(1) # parou na 1ª reprovação por texto, sem gastar outras tentativas
      expect(photo.cost_usd.to_f).to eq(0.31) # geração + conferência + cenário + ponto de apoio + conferência da montagem
    end

    it "montagem no cenário sem naturalidade: entrega o recorte real em fundo de estúdio" do
      job.update!(count: 2)
      job.photos.create!(kind: "gerada", position: 0, mime: "image/png", data: png)
      stub_request(:get, "https://http2.mlstatic.com/D_111.jpg").to_return(status: 200, body: "real")
      allow(Catalog::Images::Tools).to receive(:cutout).and_return("recorte")
      allow(Catalog::Images::Tools).to receive(:scene).and_return("montada")
      allow(Catalog::Images::Tools).to receive(:white).with("recorte").and_return("estudio")
      stub_request(:post, "https://openrouter.ai/api/v1/chat/completions").with { |r| JSON.parse(r.body)["modalities"].present? }.to_return(status: 200, body: gen_body)
      texto = { choices: [ { message: { content: { aprovada: false, textos_iguais: false, motivo: "texto errado" }.to_json } } ], usage: { cost: 0.01 } }.to_json
      spot = { choices: [ { message: { content: { apoio_y: 0.8, centro_x: 0.5 }.to_json } } ], usage: { cost: 0.01 } }.to_json
      flutua = { choices: [ { message: { content: { natural: false, produto_igual: true, motivo: "flutuando" }.to_json } } ], usage: { cost: 0.01 } }.to_json
      answers = [ texto, spot, flutua, spot, flutua ]
      stub_request(:post, "https://openrouter.ai/api/v1/chat/completions").with { |r| JSON.parse(r.body)["modalities"].nil? }.to_return { { status: 200, body: answers.shift } }

      Ai::PhotoGenerator.call(job)

      photo = job.reload.generated.last
      expect(photo.data).to eq("estudio")
      expect(photo.check["motivo"]).to include("fundo de estúdio")
    end

    it "sem imagem fiel em 3 tentativas: não entrega e devolve o crédito" do
      allow(Catalog::Images::Tools).to receive(:cutout).and_raise(Catalog::Images::Tools::Error, "sem recorte")
      stub_request(:get, "https://http2.mlstatic.com/D_111.jpg").to_return(status: 200, body: "real")
      company.update!(images_free: false)
      Credits::Ledger.grant!(company, 5, source: "compra", description: "teste")
      stub_request(:post, "https://openrouter.ai/api/v1/chat/completions").with { |r| JSON.parse(r.body)["modalities"].present? }.to_return(status: 200, body: gen_body)
      stub_request(:post, "https://openrouter.ai/api/v1/chat/completions").with { |r| JSON.parse(r.body)["modalities"].nil? }.to_return(status: 200, body: verdict(false))

      expect { Ai::PhotoGenerator.call(job) }.to raise_error(Ai::PhotoGenerator::Error, /não conseguiu manter o produto idêntico.*crédito voltou/)
      expect(job.reload.generated).to be_empty
      expect(Credits::Ledger.balance(company)).to eq(5)
    end
  end

  it "lista as fotos do anúncio e cria o pedido (só admin), gerando pela OpenRouter com as fotos de referência" do
    get "/api/items/MLB1/photos", params: { account_id: account.id }, headers: auth_headers(member)
    expect(json["pictures"]).to eq([ { "id" => "111-MLB", "url" => "https://http2.mlstatic.com/D_111.jpg" } ])
    expect(json["ai_configured"]).to be(true)

    body = { account_id: account.id, count: 2, instructions: "fundo branco", reference_urls: [ "https://http2.mlstatic.com/D_111.jpg" ],
             uploads: [ "data:image/png;base64,#{Base64.strict_encode64(png)}" ] }
    post "/api/items/MLB1/photos", params: body, headers: auth_headers(member), as: :json
    expect(response).to have_http_status(:forbidden)

    post "/api/items/MLB1/photos", params: body, headers: auth_headers(admin), as: :json
    expect(response).to have_http_status(:created)
    job = MlPhotoJob.last
    expect(job.uploaded_references.size).to eq(1)

    openrouter = stub_request(:post, "https://openrouter.ai/api/v1/chat/completions")
      .with { |req| JSON.parse(req.body).then { |b| b["modalities"] == %w[image text] && b["messages"][0]["content"].size == 3 } }
      .to_return(status: 200, body: { choices: [ { message: { images: [ { image_url: { url: "data:image/png;base64,#{Base64.strict_encode64(png)}" } } ] } } ],
                                      usage: { cost: 0.134 } }.to_json)
    # conferência de fidelidade (24/12/2026): o modelo de ler fotos compara a gerada com as referências
    check = stub_request(:post, "https://openrouter.ai/api/v1/chat/completions")
      .with { |req| JSON.parse(req.body)["modalities"].nil? }
      .to_return(status: 200, body: { choices: [ { message: { content: { aprovada: true, diferencas: [], motivo: "igual" }.to_json } } ], usage: { cost: 0.01 } }.to_json)
    perform_enqueued_jobs

    expect(openrouter).to have_been_requested.twice
    expect(check).to have_been_requested.twice
    expect(job.reload).to have_attributes(status: "pronto", error: nil)
    expect(job.generated.size).to eq(2)
    expect(job.generated.map(&:cost_usd)).to all(eq(0.144))
    expect(job.generated.map(&:attempts)).to all(eq(1))

    get "/api/photo_images/#{job.generated.first.id}", params: { account_id: account.id }, headers: auth_headers(member)
    expect(response.body.b).to eq(png)
    expect(response.media_type).to eq("image/png")
  end

  it "sem a chave da IA do Lunna o pedido fica com erro e a mensagem de indisponível" do
    PlatformSetting.current.update!(openrouter_api_key: nil)
    post "/api/items/MLB1/photos", params: { account_id: account.id, count: 1, reference_urls: [ "https://x/1.jpg" ] },
                                   headers: auth_headers(admin), as: :json
    perform_enqueued_jobs
    expect(MlPhotoJob.last).to have_attributes(status: "erro", error: Ai::Platform::UNAVAILABLE)
  end

  it "reprovar tira a imagem da tela e da publicação, mas o custo segue no pedido; custos também em R$" do
    allow(Fx::UsdBrl).to receive(:info).and_return(rate: 5.5, date: "2026-12-11", source: "PTAX (Banco Central)")
    job = account.ml_photo_jobs.create!(item_id: "MLB1", count: 2, status: "pronto")
    bad = job.photos.create!(kind: "gerada", position: 0, mime: "image/png", data: png, cost_usd: 0.142, approved: true)
    job.photos.create!(kind: "gerada", position: 1, mime: "image/png", data: png, cost_usd: 0.143)

    delete "/api/photo_images/#{bad.id}", params: { account_id: account.id }, headers: auth_headers(member), as: :json
    expect(response).to have_http_status(:forbidden)

    delete "/api/photo_images/#{bad.id}", params: { account_id: account.id }, headers: auth_headers(admin), as: :json
    expect(response).to have_http_status(:ok)
    expect(bad.reload).to have_attributes(approved: false)
    expect(bad.rejected_at).to be_present

    get "/api/items/MLB1/photos", params: { account_id: account.id }, headers: auth_headers(admin)
    listed = json["jobs"].first
    expect(listed).to include("cost_usd" => 0.285, "cost_brl" => 1.57, "usd_brl" => 5.5)
    expect(listed["photos"].find { |p| p["id"] == bad.id }).to include("rejected" => true, "cost_brl" => 0.78)
  end

  it "Adicionar foto gera mais uma imagem no mesmo pedido (só admin, até 10, não em pedido publicado)" do
    job = account.ml_photo_jobs.create!(item_id: "MLB1", count: 2, status: "pronto")
    2.times { |i| job.photos.create!(kind: "gerada", position: i, mime: "image/png", data: png) }

    post "/api/photo_jobs/#{job.id}/add_photo", params: { account_id: account.id }, headers: auth_headers(member), as: :json
    expect(response).to have_http_status(:forbidden)

    expect {
      post "/api/photo_jobs/#{job.id}/add_photo", params: { account_id: account.id }, headers: auth_headers(admin), as: :json
    }.to have_enqueued_job(Ai::PhotoGenerationJob).with(job.id)
    expect(json).to include("count" => 3, "status" => "gerando")

    post "/api/photo_jobs/#{job.id}/add_photo", params: { account_id: account.id }, headers: auth_headers(admin), as: :json
    expect(response).to have_http_status(:unprocessable_content) # ainda gerando

    job.reload.update!(status: "pronto", count: 10)
    post "/api/photo_jobs/#{job.id}/add_photo", params: { account_id: account.id }, headers: auth_headers(admin), as: :json
    expect(json["errors"].first).to include("Limite de 10")

    job.update!(status: "publicado", count: 3)
    post "/api/photo_jobs/#{job.id}/add_photo", params: { account_id: account.id }, headers: auth_headers(admin), as: :json
    expect(json["errors"].first).to include("já foi publicado")
  end

  it "um pedido novo continua limitado a 6 imagens" do
    expect(account.ml_photo_jobs.new(item_id: "MLB1", count: 7, status: "gerando")).not_to be_valid
    job = account.ml_photo_jobs.create!(item_id: "MLB1", count: 6, status: "pronto")
    expect(job.update(count: 7)).to be(true)
  end

  it "publica no ML só as aprovadas, com confirmação, mantendo as fotos que já estavam" do
    job = account.ml_photo_jobs.create!(item_id: "MLB1", count: 2, status: "pronto")
    ok = job.photos.create!(kind: "gerada", position: 0, mime: "image/png", data: png)
    job.photos.create!(kind: "gerada", position: 1, mime: "image/png", data: png)

    patch "/api/photo_images/#{ok.id}", params: { account_id: account.id, approved: true }, headers: auth_headers(admin), as: :json
    expect(ok.reload.approved).to be(true)

    post "/api/photo_jobs/#{job.id}/publish", params: { account_id: account.id }, headers: auth_headers(admin), as: :json
    expect(response).to have_http_status(:unprocessable_content)

    upload = stub_request(:post, "https://api.mercadolibre.com/pictures/items/upload")
      .with(headers: { "Content-Type" => %r{multipart/form-data; boundary=} })
      .to_return(status: 201, body: { id: "999-MLB" }.to_json)
    put = stub_request(:put, "https://api.mercadolibre.com/items/MLB1")
      .with(body: { pictures: [ { id: "111-MLB" }, { id: "999-MLB" } ] }.to_json)
      .to_return(status: 200, body: "{}")

    post "/api/photo_jobs/#{job.id}/publish", params: { account_id: account.id, confirm: true }, headers: auth_headers(admin), as: :json

    expect(response).to have_http_status(:ok)
    expect(upload).to have_been_requested.once
    expect(put).to have_been_requested.once
    expect(json["published"]).to eq(1)
    expect(job.reload).to have_attributes(status: "publicado")
    expect(ok.reload.ml_picture_id).to eq("999-MLB")
  end

  it "anúncio de catálogo: não sobe nada, oferece o tradicional do mesmo produto e publica nele" do
    job = account.ml_photo_jobs.create!(item_id: "MLB1", count: 1, status: "pronto")
    photo = job.photos.create!(kind: "gerada", position: 0, mime: "image/png", data: png, approved: true)
    WebMock.reset!
    stub_request(:get, /olinda\.bcb\.gov\.br|economia\.awesomeapi\.com\.br/).to_return(status: 503)
    stub_request(:get, %r{\Ahttps://api\.mercadolibre\.com/items/MLB1\?})
      .to_return(status: 200, body: { id: "MLB1", catalog_listing: true, user_product_id: "MLBU1", pictures: pictures }.to_json)
    stub_request(:get, %r{\Ahttps://api\.mercadolibre\.com/items/MLB2\?})
      .to_return(status: 200, body: { id: "MLB2", catalog_listing: false, user_product_id: "MLBU1", status: "active",
                                      pictures: [ { id: "222-MLB" } ] }.to_json)
    stub_request(:get, %r{/users/#{account.seller_id}/items/search\?})
      .to_return(status: 200, body: { results: %w[MLB1 MLB2] }.to_json)
    upload = stub_request(:post, "https://api.mercadolibre.com/pictures/items/upload").to_return(status: 201, body: { id: "999-MLB" }.to_json)

    post "/api/photo_jobs/#{job.id}/publish", params: { account_id: account.id, confirm: true }, headers: auth_headers(admin), as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(json["message"]).to include("anúncio de catálogo", "MLB2")
    expect(json["alternatives"]).to eq([ { "item_id" => "MLB2", "status" => "active", "pictures" => 1 } ])
    expect(upload).not_to have_been_requested

    post "/api/photo_jobs/#{job.id}/publish", params: { account_id: account.id, confirm: true, target_item_id: "MLB9" },
                                              headers: auth_headers(admin), as: :json
    expect(json["message"]).to include("Só dá para publicar")

    put = stub_request(:put, "https://api.mercadolibre.com/items/MLB2")
      .with(body: { pictures: [ { id: "222-MLB" }, { id: "999-MLB" } ] }.to_json).to_return(status: 200, body: "{}")
    post "/api/photo_jobs/#{job.id}/publish", params: { account_id: account.id, confirm: true, target_item_id: "MLB2" },
                                              headers: auth_headers(admin), as: :json
    expect(response).to have_http_status(:ok)
    expect(put).to have_been_requested
    expect(job.reload).to have_attributes(status: "publicado", published_item_id: "MLB2")
    expect(photo.reload.ml_picture_id).to eq("999-MLB")
  end

  it "se a troca das fotos falhar depois de subir, a próxima tentativa reaproveita as imagens já enviadas" do
    job = account.ml_photo_jobs.create!(item_id: "MLB1", count: 1, status: "pronto")
    job.photos.create!(kind: "gerada", position: 0, mime: "image/png", data: png, approved: true, ml_picture_id: "777-MLB")
    upload = stub_request(:post, "https://api.mercadolibre.com/pictures/items/upload")
    put = stub_request(:put, "https://api.mercadolibre.com/items/MLB1")
      .with(body: { pictures: [ { id: "111-MLB" }, { id: "777-MLB" } ] }.to_json).to_return(status: 200, body: "{}")

    post "/api/photo_jobs/#{job.id}/publish", params: { account_id: account.id, confirm: true }, headers: auth_headers(admin), as: :json

    expect(response).to have_http_status(:ok)
    expect(upload).not_to have_been_requested
    expect(put).to have_been_requested
  end

  it "publica na ordem escolhida (a primeira é a capa) e só as novas que estão na ordem" do
    job = account.ml_photo_jobs.create!(item_id: "MLB1", count: 2, status: "pronto")
    first = job.photos.create!(kind: "gerada", position: 0, mime: "image/png", data: png, approved: true, ml_picture_id: "777-MLB")
    job.photos.create!(kind: "gerada", position: 1, mime: "image/png", data: png, approved: true, ml_picture_id: "888-MLB")
    put = stub_request(:put, "https://api.mercadolibre.com/items/MLB1")
      .with(body: { pictures: [ { id: "777-MLB" }, { id: "111-MLB" } ] }.to_json).to_return(status: 200, body: "{}")

    post "/api/photo_jobs/#{job.id}/publish", params: { account_id: account.id, confirm: true, order: [ "new:#{first.id}" ] },
                                              headers: auth_headers(admin), as: :json

    expect(response).to have_http_status(:ok)
    expect(put).to have_been_requested # a atual (111) que faltou na ordem entra no fim; a 888 ficou de fora
    expect(json["published"]).to eq(1)
  end

  it "exclui do anúncio a foto atual que o usuário tirou antes de publicar (14/12/2026)" do
    job = account.ml_photo_jobs.create!(item_id: "MLB1", count: 1, status: "pronto")
    first = job.photos.create!(kind: "gerada", position: 0, mime: "image/png", data: png, approved: true, ml_picture_id: "777-MLB")
    put = stub_request(:put, "https://api.mercadolibre.com/items/MLB1")
      .with(body: { pictures: [ { id: "777-MLB" } ] }.to_json).to_return(status: 200, body: "{}")

    post "/api/photo_jobs/#{job.id}/publish", params: { account_id: account.id, confirm: true, order: [ "new:#{first.id}" ], remove: [ "ml:111-MLB" ] },
                                              headers: auth_headers(admin), as: :json

    expect(response).to have_http_status(:ok)
    expect(put).to have_been_requested # a 111 saiu
  end

  it "confere a capa pela IA de visão e devolve os motivos quando foge do padrão do ML" do
    job = account.ml_photo_jobs.create!(item_id: "MLB1", count: 1, status: "pronto")
    photo = job.photos.create!(kind: "gerada", position: 0, mime: "image/png", data: png)
    vision = stub_request(:post, "https://openrouter.ai/api/v1/chat/completions")
      .with { |req| JSON.parse(req.body)["model"] == Ai::Platform.vision_model }
      .to_return(status: 200, body: { choices: [ { message: { content: { white_background: false, no_text: false, no_logo_watermark: true,
        no_border: true, whole_product: true, single_scene: true, sharp: true }.to_json } } ] }.to_json)

    post "/api/photo_jobs/#{job.id}/check_cover", params: { account_id: account.id, ref: "new:#{photo.id}" }, headers: auth_headers(admin), as: :json

    expect(vision).to have_been_requested
    expect(json).to eq("ok" => false, "reasons" => [ "fundo não é branco", "tem texto na imagem" ])

    post "/api/photo_jobs/#{job.id}/check_cover", params: { account_id: account.id, ref: "new:#{photo.id}" }, headers: auth_headers(member), as: :json
    expect(response).to have_http_status(:forbidden)
  end

  describe "baixar todas e excluir fotos atuais antes de publicar (14/12/2026)" do
    it "baixa as geradas (menos as excluídas) num .zip" do
      job = account.ml_photo_jobs.create!(item_id: "MLB1", count: 2, status: "pronto")
      job.photos.create!(kind: "gerada", position: 0, mime: "image/png", data: png)
      job.photos.create!(kind: "gerada", position: 1, mime: "image/png", data: png, rejected_at: Time.current)
      get "/api/photo_jobs/#{job.id}/download", params: { account_id: account.id }, headers: auth_headers(admin)
      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("application/zip")
      expect(response.body.b.scan("MLB1-ia-").size).to eq(2) # 1 arquivo: nome no cabeçalho local e no diretório central
    end
  end

  it "Excluir e gerar nova: tira a imagem e pede mais uma no mesmo pedido (14/12/2026)" do
    allow(Ai::Platform).to receive(:configured?).and_return(true)
    job = account.ml_photo_jobs.create!(item_id: "MLB1", count: 1, status: "pronto")
    photo = job.photos.create!(kind: "gerada", position: 0, mime: "image/png", data: png)
    post "/api/photo_images/#{photo.id}/replace", params: { account_id: account.id }, headers: auth_headers(admin), as: :json
    expect(response).to have_http_status(:ok)
    expect(photo.reload.rejected_at).to be_present
    expect(job.reload).to have_attributes(count: 2, status: "gerando")
  end
end

