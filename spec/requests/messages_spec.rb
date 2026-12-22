require "rails_helper"

RSpec.describe "Mensagens (/api/messages)", type: :request do
  let(:company) { create(:company) }
  let(:member) { create(:user, company: company) }
  let(:editor) { create(:user, :editor, company: company) }
  let(:admin) { create(:user, :admin, company: company) }
  let(:account) { create(:ml_account, company: company, seller_id: 430) }
  let(:ml) { "https://api.mercadolibre.com" }

  def ml_message(id, from, to, text, at)
    { id: id, from: { user_id: from }, to: { user_id: to }, text: text, status: "available",
      message_date: { created: at, read: nil }, message_moderation: { status: "clean" } }
  end

  def stub_pack(pack, messages, status: "active", substatus: nil)
    stub_request(:get, %r{#{ml}/messages/packs/#{pack}/sellers/430\?})
      .to_return(status: 200, body: { paging: { total: messages.size }, messages: messages, seller_max_message_length: 350,
                                      conversation_status: { status: status, substatus: substatus, claim_ids: [] } }.to_json)
  end

  before do
    allow(Ml::OAuth).to receive(:refresh!)
    MlOrder.create!(order_id: 10, ml_account: account, status: "paid", date_created: 2.days.ago, total_amount: 50, buyer_nickname: "COMPRA1")
    MlOrderItem.create!(order_id: 10, item_id: "MLB1", sku: "S", title: "Secador", quantity: 1, unit_price: 50, sale_fee: 5)
  end

  describe Ml::Sync::Messages do
    let(:client) { Ml::Client.new(access_token: "tok", sleeper: ->(_) { }) }

    it "importa as conversas das vendas sem marcar como lidas e marca a venda como conferida" do
      stub_request(:get, %r{#{ml}/messages/unread}).to_return(status: 200, body: { results: [] }.to_json)
      read = stub_pack(10, [ ml_message("a", 99, 430, "Chegou quebrado", "2026-11-07T10:00:00Z") ])

      described_class.call(client, account)

      conv = account.ml_conversations.sole
      expect(conv).to have_attributes(pack_id: 10, buyer_id: 99, status: "active", last_from: "buyer", unread_count: 1, seller_max_length: 350)
      expect(read.with(query: hash_including(mark_as_read: "false"))).to have_been_requested
      expect(MlOrder.find_by(order_id: 10).messages_checked_at).to be_present
    end

    it "aviso do ML depois da resposta do vendedor não deixa a conversa aguardando; pergunta do ML antes da resposta deixa" do
      MlOrder.find_by(order_id: 10).update!(buyer_id: 99)
      stub_request(:get, %r{#{ml}/messages/unread}).to_return(status: 200, body: { results: [] }.to_json)
      ml_question = ml_message("a", 7777, 430, "Qual resposta você pode oferecer?", "2026-11-12T00:02:00Z")
      stub_pack(10, [ ml_question ])
      described_class.call(client, account)
      expect(account.ml_conversations.sole.last_from).to eq("buyer") # o ML pede resposta: aguardando o vendedor

      MlOrder.find_by(order_id: 10).update!(messages_checked_at: nil)
      stub_pack(10, [ ml_question, ml_message("b", 430, 7777, "Acione a garantia.", "2026-11-12T09:11:00Z"),
                      ml_message("c", 7777, 430, "Resposta enviada ao comprador.", "2026-11-12T09:12:00Z") ])
      described_class.call(client, account)
      conv = account.ml_conversations.sole
      expect(conv.reload.last_from).to eq("seller")
      expect(conv.awaiting_seller?).to be(false)

      conv.update_columns(last_from: "buyer") # guardada pela regra antiga
      described_class.recompute_last_from(account)
      expect(conv.reload.last_from).to eq("seller")
    end
  end

  it "lista primeiro as que aguardam o vendedor e envia a mensagem (admin, confirmação, até 350 caracteres)" do
    account.ml_conversations.create!(pack_id: 10, buyer_id: 99, status: "active", messages_count: 1, last_from: "buyer",
                                     last_message_at: 1.hour.ago, seller_max_length: 350,
                                     messages: [ { "id" => "a", "from" => 99, "to" => 430, "text" => "Chegou quebrado", "date" => "2026-11-07T10:00:00Z" } ])

    get "/api/messages", params: { account_id: account.id }, headers: auth_headers(member)
    expect(json["counts"]).to eq("aguardando" => 1, "todas" => 1)
    c = json["conversations"].first
    expect(c).to include("pack_id" => 10, "can_send" => true, "awaiting" => true)
    expect(c["order"]["items"].first["title"]).to eq("Secador")
    expect(c["messages"].first).to include("mine" => false, "text" => "Chegou quebrado")

    post "/api/messages/10/send", params: { account_id: account.id, text: "Olá! Vamos resolver.", confirm: true }, headers: auth_headers(member)
    expect(response).to have_http_status(:forbidden)
    post "/api/messages/10/send", params: { account_id: account.id, text: "x" * 351, confirm: true }, headers: auth_headers(admin)
    expect(response).to have_http_status(:unprocessable_content)

    sent = stub_request(:post, %r{#{ml}/messages/packs/10/sellers/430})
      .with(body: { from: { user_id: 430 }, to: { user_id: 99 }, text: "Olá! Vamos resolver." }.to_json).to_return(status: 200, body: "{}")
    stub_pack(10, [ ml_message("a", 99, 430, "Chegou quebrado", "2026-11-07T10:00:00Z"), ml_message("b", 430, 99, "Olá! Vamos resolver.", "2026-11-07T11:00:00Z") ])

    post "/api/messages/10/send", params: { account_id: account.id, text: "Olá! Vamos resolver.", confirm: true }, headers: auth_headers(admin)

    expect(response).to have_http_status(:ok)
    expect(sent).to have_been_requested.once
    expect(json["conversation"]).to include("awaiting" => false)
    expect(account.ml_message_sends.sole).to have_attributes(ok: true)
  end

  describe "IA, anexos e cidade (21/12/2026)" do
    let!(:conv) do
      account.ml_conversations.create!(pack_id: 10, buyer_id: 99, status: "active", messages_count: 2, last_from: "buyer", seller_max_length: 350,
                                       messages: [ { "id" => "a", "from" => 99, "to" => 430, "text" => "Chegou sem o difusor", "date" => "2026-12-20T10:00:00Z" },
                                                   { "id" => "b", "from" => 430, "to" => 99, "text" => "Oi! Vamos ver. Equipe Loja", "date" => "2026-12-20T11:00:00Z" },
                                                   { "id" => "c", "from" => 99, "to" => 430, "text" => "E aí?", "date" => "2026-12-21T09:00:00Z",
                                                     "attachments" => [ { "original_filename" => "foto.jpg" } ] } ])
    end
    let(:png) { "data:image/png;base64,#{Base64.strict_encode64('PNGDATA')}" }

    before { MlOrder.find(10).update!(buyer_city: "Palhoça", buyer_state: "SC", buyer_name: "Ana") }

    it "a IA recebe a conversa inteira (com o que a loja já mandou), a venda e o produto; nada é enviado" do
      stub_request(:get, %r{#{ml}/items/MLB1}).to_return(status: 200, body: { id: "MLB1", attributes: [ { name: "Voltagem", value_name: "220V" } ] }.to_json)
      stub_request(:get, %r{#{ml}/items/MLB1/description}).to_return(status: 200, body: { plain_text: "Acompanha difusor." }.to_json)
      seen = nil
      allow(Ai::JsonChat).to receive(:call) { |_, **kw| seen = kw; { "answer" => "Oi, Ana! Vou enviar o difusor hoje. Equipe Loja", "confidence" => "alta" } }
      post "/api/messages/10/suggest", params: { account_id: account.id }, headers: auth_headers(admin)
      expect(response).to have_http_status(:ok)
      expect(json).to include("answer" => "Oi, Ana! Vou enviar o difusor hoje. Equipe Loja", "too_long" => false)
      expect(seen[:user]).to include("Comprador: Chegou sem o difusor", "Loja: Oi! Vamos ver. Equipe Loja", "Comprador: E aí? [anexos: foto.jpg]",
                                     "1× Secador (SKU S)", "Palhoça/SC", "Voltagem: 220V", "Acompanha difusor.")
      expect(seen[:system]).to include("no máximo 350 caracteres")
      expect(WebMock).not_to have_requested(:post, %r{#{ml}/messages})
    end

    it "anexo: só JPG, PNG ou PDF até 5 MB; sobe ao ML e vai junto da mensagem pelo id" do
      post "/api/messages/10/attachments", params: { account_id: account.id, data: "data:text/plain;base64,eA==", name: "a.txt" }, headers: auth_headers(admin), as: :json
      expect(json["errors"].first).to include("JPG, PNG ou PDF")
      big = "data:application/pdf;base64,#{Base64.strict_encode64('x' * (5.megabytes + 1))}"
      post "/api/messages/10/attachments", params: { account_id: account.id, data: big, name: "a.pdf" }, headers: auth_headers(admin), as: :json
      expect(json["errors"].first).to include("5 MB")

      up = stub_request(:post, "#{ml}/messages/attachments?tag=post_sale&site_id=MLB").with { |r| r.body.include?("PNGDATA") && r.body.include?('filename="nota fiscal.png"') }
                                                                                       .to_return(status: 200, body: { id: "ATT-1" }.to_json)
      post "/api/messages/10/attachments", params: { account_id: account.id, data: png, name: "nota fiscal.png" }, headers: auth_headers(admin), as: :json
      expect(response).to have_http_status(:created)
      expect(json).to include("id" => "ATT-1", "name" => "nota fiscal.png")
      expect(up).to have_been_requested.once

      sent = stub_request(:post, %r{#{ml}/messages/packs/10/sellers/430})
        .with(body: { from: { user_id: 430 }, to: { user_id: 99 }, text: "Segue a nota.", attachments: [ "ATT-1" ] }.to_json).to_return(status: 200, body: "{}")
      stub_pack(10, [])
      post "/api/messages/10/send", params: { account_id: account.id, text: "Segue a nota.", confirm: true, attachments: [ { id: "ATT-1", name: "nota fiscal.png" } ] },
                                    headers: auth_headers(admin), as: :json
      expect(response).to have_http_status(:ok)
      expect(sent).to have_been_requested.once
      expect(account.ml_message_sends.last.text).to include("[anexos: nota fiscal.png]")
    end

    it "anexo recusado pelo ML vira mensagem em português" do
      stub_request(:post, %r{#{ml}/messages/attachments}).to_return(status: 400, body: { error: "invalid_extension", message: "bad" }.to_json)
      post "/api/messages/10/attachments", params: { account_id: account.id, data: png, name: "x.png" }, headers: auth_headers(admin), as: :json
      expect(json["errors"].first).to eq("O Mercado Livre recusou o anexo: o tipo do arquivo não é aceito.")
    end

    it "a lista traz a cidade/UF do comprador" do
      get "/api/messages", params: { account_id: account.id }, headers: auth_headers(member)
      expect(json["conversations"].first["buyer"]).to include("name" => "Ana", "city" => "Palhoça/SC")
    end
  end

  it "pontos do menu: reclamações, perguntas e mensagens a atender" do
    account.ml_conversations.create!(pack_id: 10, buyer_id: 99, status: "active", messages_count: 1, last_from: "buyer")
    account.ml_conversations.create!(pack_id: 11, buyer_id: 98, status: "blocked", messages_count: 1, last_from: "buyer")
    account.ml_questions.create!(question_id: 1, status: "UNANSWERED", text: "Tem?")

    get "/api/attention", params: { account_id: account.id }, headers: auth_headers(member)

    expect(json).to eq("claims" => 0, "questions" => 1, "messages" => 1)
  end

  it "excluir conversa tira do Lunna e ela volta se o comprador escrever de novo" do
    conv = account.ml_conversations.create!(pack_id: 10, buyer_id: 99, status: "active", messages_count: 1, last_from: "buyer", last_message_at: 1.hour.ago)

    delete "/api/messages/10", params: { account_id: account.id }, headers: auth_headers(editor)
    expect(response).to have_http_status(:ok)
    get "/api/messages", params: { account_id: account.id, view: "todas" }, headers: auth_headers(member)
    expect(json["conversations"]).to eq([])

    conv.update!(last_message_at: Time.current + 1.minute)
    get "/api/messages", params: { account_id: account.id, view: "todas" }, headers: auth_headers(member)
    expect(json["conversations"].size).to eq(1)
  end

  it "conversa com o assistente de IA do ML: a resposta vai para o caminho da conversa e para o agente" do
    account.ml_conversations.create!(pack_id: 10, buyer_id: 99, status: "active", messages_count: 1, last_from: "buyer", seller_max_length: 350,
                                     conversation_path: "/packs/10/sellers/430/conversations/ai-seller", agent_id: 777)
    sent = stub_request(:post, %r{#{ml}/messages/packs/10/sellers/430/conversations/ai-seller})
      .with(body: { from: { user_id: 430 }, to: { user_id: 777 }, text: "Garantia de 12 meses." }.to_json).to_return(status: 200, body: "{}")
    stub_pack(10, [ ml_message("a", 777, 430, "O comprador quer saber da garantia", "2026-11-10T10:00:00Z") ])

    post "/api/messages/10/send", params: { account_id: account.id, text: "Garantia de 12 meses.", confirm: true }, headers: auth_headers(admin)

    expect(response).to have_http_status(:ok)
    expect(sent).to have_been_requested.once
  end

  it "conversa bloqueada pelo ML não envia" do
    account.ml_conversations.create!(pack_id: 10, buyer_id: 99, status: "blocked", substatus: "blocked_by_cancelled_order", messages_count: 1, last_from: "buyer")

    post "/api/messages/10/send", params: { account_id: account.id, text: "Oi", confirm: true }, headers: auth_headers(admin)

    expect(response).to have_http_status(:unprocessable_content)
    expect(json["errors"].first).to include("pedido cancelado")
  end

  it "respostas padrão de mensagem ficam separadas e limitadas a 350 caracteres" do
    post "/api/question_templates", params: { account_id: account.id, kind: "mensagem", title: "Longa", body: "x" * 351 }, headers: auth_headers(admin)
    expect(response).to have_http_status(:unprocessable_content)
    post "/api/question_templates", params: { account_id: account.id, kind: "mensagem", title: "Envio", body: "Seu pedido já foi enviado!" }, headers: auth_headers(admin)
    expect(response).to have_http_status(:created)

    get "/api/question_templates", params: { account_id: account.id, kind: "mensagem" }, headers: auth_headers(member)
    expect(json["templates"].map { |t| t["title"] }).to eq([ "Envio" ])
    get "/api/question_templates", params: { account_id: account.id }, headers: auth_headers(member)
    expect(json["templates"]).to eq([])
  end
end
