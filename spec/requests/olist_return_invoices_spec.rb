require "rails_helper"

# Nota de devolução pelo Olist (22/12/2026), vendas Agência/Flex. Olist (v3 e v2) é dublê: nenhuma nota real sai daqui.
RSpec.describe "/api/claims/olist_return_invoices", type: :request do
  include ActiveJob::TestHelper

  let(:company) { create(:company) }
  let(:admin) { create(:user, :admin, company: company) }
  let(:account) { create(:ml_account, company: company, nickname: "LOJA_B") }
  let(:olist) { instance_double(Olist::Client) }
  let(:v2) { instance_double(Olist::ApiV2) }
  let(:sale_key) { "3526" + "1" * 40 }

  def order(id, logistic: "xd_drop_off", pack: nil, sku: "SKU-1", qty: 1)
    MlOrder.create!(order_id: id, ml_account: account, status: "paid", date_created: 10.days.ago, total_amount: 100, pack_id: pack,
                    shipment: { "logistic_type" => logistic }, buyer_name: "Ana Souza")
    MlOrderItem.create!(order_id: id, item_id: "MLB#{id}", sku: sku, title: "Secador", quantity: qty, unit_price: 100)
  end

  def claim(id, order_id, reason: "broken_item", status: "delivered")
    MlClaim.create!(ml_account: account, claim_id: id, claim_type: "mediations", stage: "dispute", status: "closed", order_id: order_id,
                    resource: "order", resource_id: order_id, date_created: 5.days.ago, details_synced_at: Time.current, reason_name: reason,
                    devolution: { "status" => status, "shipments" => [ { "type" => "return", "shipment_id" => 9 } ] })
  end

  def sale_note(id, situacao: 7, cfop: "6102", items: nil)
    { "id" => id, "numero" => "002947", "serie" => "2", "situacao" => situacao.to_s, "chaveAcesso" => sale_key, "dataEmissao" => "2026-12-01",
      "cliente" => { "id" => 88 }, "valorProdutos" => 200.0, "valorDesconto" => 20.0,
      "itens" => items || [ { "idProduto" => 777, "codigo" => "SKU-1", "descricao" => "Secador", "unidade" => "UN", "quantidade" => 1,
                              "valorUnitario" => 100.0, "ncm" => "85163100", "cfop" => cfop },
                            { "idProduto" => 778, "codigo" => "SKU-OUTRA", "descricao" => "Escova", "unidade" => "UN", "quantidade" => 1,
                              "valorUnitario" => 100.0, "ncm" => "96032900", "cfop" => cfop } ] }
  end

  before do
    create(:olist_connection, company: company, api_v2_token: "tok-v2")
    allow(Olist::Client).to receive(:new).and_return(olist)
    allow(Olist::ApiV2).to receive(:new).and_return(v2)
    allow(olist).to receive(:entry_notes).and_return("itens" => [ { "id" => 500 } ])
    allow(olist).to receive(:invoice).with(500).and_return(
      "numero" => "002195", "finalidade" => "4", "idNaturezaOperacao" => 339, "itens" => [ { "naturezaOperacao" => "Devolução de venda de terceiros" } ])
    allow(olist).to receive(:contact).with(88).and_return(
      "codigo" => "C88", "nome" => "Ana Souza", "tipoPessoa" => "F", "cpfCnpj" => "123.456.789-09",
      "endereco" => { "endereco" => "Rua A", "numero" => "10", "bairro" => "Centro", "municipio" => "Recife", "cep" => "50000-000", "uf" => "PE" })
    Rails.cache.clear
  end

  it "conferência: nota de venda pelo carrinho, só os itens da venda, CFOP 2202, sugestão pelo motivo e o que impede" do
    order(9001, pack: 7001)
    order(9002, logistic: "fulfillment")
    order(9003, sku: "SKU-1")
    claim(1, 9001)                                   # Agência, avariado
    claim(2, 9002, reason: "different_color_or_size") # Full: pelo ML
    claim(3, 9003, reason: "undelivered_repentant_buyer")
    allow(olist).to receive(:invoices).with(tipo: "S", numeroPedidoEcommerce: "9001").and_return("itens" => [])
    allow(olist).to receive(:invoices).with(tipo: "S", numeroPedidoEcommerce: "7001").and_return("itens" => [ { "id" => 41, "situacao" => "7" } ])
    allow(olist).to receive(:invoices).with(tipo: "S", numeroPedidoEcommerce: "9003").and_return("itens" => [ { "id" => 43, "situacao" => "3" } ])
    allow(olist).to receive(:invoice).with(41).and_return(sale_note(41))
    allow(olist).to receive(:invoice).with(43).and_return(sale_note(43, situacao: 3, cfop: "5102"))

    post "/api/claims/olist_return_invoices/preview", params: { account_id: account.id, claim_ids: [ 1, 2, 3 ] }, headers: auth_headers(admin)

    expect(json["nature"]).to include("id" => 339, "name" => "Devolução de venda de terceiros")
    agencia, full, cancelada = json["claims"]
    expect(agencia).to include("ready" => true, "cfop" => "2202", "total" => 100.0)
    expect(agencia["sale_invoice"]).to include("number" => "002947", "key" => sale_key, "cancelled" => false)
    expect(agencia["items"].map { |i| i["codigo"] }).to eq([ "SKU-1" ]) # a escova é de outra venda do carrinho
    expect(agencia["suggestion"]).to include("restock" => false)
    expect(full["problems"].join).to include("Full")
    expect(cancelada["suggestion"]).to include("restock" => true)
    expect(cancelada["cfop"]).to eq("1202")
    expect(cancelada["problems"]).to include("a nota de venda nº 002947 está cancelada no Olist")
    expect(cancelada["ready"]).to be(false)

    # a guia Sem nota de devolução avisa que dá para emitir pelo Olist (só fora do Full)
    get "/api/claims/returns", params: { account_id: account.id }, headers: auth_headers(admin)
    rows = json["tabs"]["sem_nota"].to_h { |r| [ r["claim_id"], r["return_invoice"] ] }
    expect(rows[1]["olist"]).to include("available" => true, "emission" => nil)
    expect(rows[2]["olist"]).to be_nil
  end

  it "emite: entrada de devolução com a nota referenciada, confere o CFOP, autoriza, estorna o estoque do avariado e sai da guia" do
    order(9001, pack: 7001)
    claim(1, 9001)
    allow(olist).to receive(:invoices).and_return("itens" => [])
    allow(olist).to receive(:invoices).with(tipo: "S", numeroPedidoEcommerce: "7001").and_return("itens" => [ { "id" => 41, "situacao" => "7" } ])
    allow(olist).to receive(:invoice).with(41).and_return(sale_note(41))
    allow(v2).to receive(:create_invoice).and_return("id" => 61, "numero" => "003100", "serie" => "2")
    allow(olist).to receive(:invoice).with(61).and_return("itens" => [ { "cfop" => "2202" } ])
    allow(olist).to receive(:authorize_invoice).with(61).and_return("situacao" => 6, "chaveAcesso" => "4126")
    allow(olist).to receive(:invoice_link).with(61).and_return("link" => "https://danfe")
    allow(olist).to receive(:reverse_invoice_stock).with(61)

    perform_enqueued_jobs do
      post "/api/claims/olist_return_invoices", params: { account_id: account.id, claims: [ { claim_id: 1, restock: false } ] }, headers: auth_headers(admin), as: :json
    end
    expect(json["results"].first).to include("ok" => true)

    expect(v2).to have_received(:create_invoice).with(hash_including(
      tipo: "E", finalidade: 4, refNFe: sale_key, id_natureza_operacao: 339, numero_pedido_ecommerce: "7001", valor_desconto: 10.0,
      obs: "Número da NF-e referenciada: 2947<br />Data de emissão da NF-e referenciada: 01/12/2026<br />" \
           "Chave de acesso da NF-e referenciada: #{sale_key}<br />Venda no Mercado Livre nº 9001",
      cliente: hash_including(nome: "Ana Souza", cpf_cnpj: "123.456.789-09", uf: "PE", atualizar_cliente: "N"),
      itens: [ { item: hash_including(id_produto: 777, codigo: "SKU-1", quantidade: 1.0, valor_unitario: 100.0, tipo: "P") } ]))
    expect(olist).to have_received(:reverse_invoice_stock).with(61)
    emission = ReturnInvoiceEmission.last
    expect(emission).to have_attributes(status: "emitida", number: "003100", cfop: "2202", stock_status: "estornado", authorized: true,
                                        link: "https://danfe", access_key: "4126", restock: false)
    expect(MlClaim.find_by(claim_id: 1).return_invoice).to include("label" => "003100-2", "source" => "olist")

    get "/api/claims/returns", params: { account_id: account.id }, headers: auth_headers(admin)
    expect(json["tabs"]["sem_nota"]).to be_empty

    # não emite duas vezes
    post "/api/claims/olist_return_invoices", params: { account_id: account.id, claims: [ { claim_id: 1, restock: true } ] }, headers: auth_headers(admin), as: :json
    expect(json["results"].first).to include("ok" => false)
    expect(v2).to have_received(:create_invoice).once

    get "/api/claims/olist_return_invoices", params: { account_id: account.id, claim_ids: [ 1 ] }, headers: auth_headers(admin)
    expect(json["emissions"]["1"]).to include("status" => "emitida", "stock_status" => "estornado")
  end

  it "CFOP errado para antes da SEFAZ; a nova tentativa continua da mesma nota; volta ao estoque lança a entrada" do
    order(9001)
    claim(1, 9001, reason: "different_color_or_size")
    allow(olist).to receive(:invoices).with(tipo: "S", numeroPedidoEcommerce: "9001").and_return("itens" => [ { "id" => 41, "situacao" => "7" } ])
    allow(olist).to receive(:invoice).with(41).and_return(sale_note(41, items: [ sale_note(41)["itens"].first ]))
    allow(v2).to receive(:create_invoice).and_return("id" => 61, "numero" => "003100", "serie" => "2")
    allow(olist).to receive(:invoice).with(61).and_return({ "itens" => [ { "cfop" => "1202" } ] }, { "itens" => [ { "cfop" => "2202" } ] })
    allow(olist).to receive(:authorize_invoice).and_return("situacao" => 6, "chaveAcesso" => "4126")
    allow(olist).to receive(:invoice_link).and_return("link" => "https://danfe")
    allow(olist).to receive(:launch_invoice_stock).and_raise(Olist::Client::Error.new(status: 400, path: "/notas/61/lancar-estoque", body: "já lançado"))

    perform_enqueued_jobs do
      post "/api/claims/olist_return_invoices", params: { account_id: account.id, claims: [ { claim_id: 1, restock: true } ] }, headers: auth_headers(admin), as: :json
    end
    emission = ReturnInvoiceEmission.last
    expect(emission.status).to eq("erro")
    expect(emission.error).to include("CFOP 1202 (esperado 2202)")
    expect(olist).not_to have_received(:authorize_invoice)

    get "/api/claims/returns", params: { account_id: account.id }, headers: auth_headers(admin)
    expect(json["tabs"]["sem_nota"].first.dig("return_invoice", "olist", "emission")).to include("status" => "erro")

    perform_enqueued_jobs do
      post "/api/claims/olist_return_invoices", params: { account_id: account.id, claims: [ { claim_id: 1, restock: true } ] }, headers: auth_headers(admin), as: :json
    end
    expect(v2).to have_received(:create_invoice).once # a mesma nota, sem criar outra
    expect(emission.reload).to have_attributes(status: "emitida", stock_status: "mantido", id: ReturnInvoiceEmission.last.id)
    expect(ReturnInvoiceEmission.count).to eq(1)
  end

  it "sem o token v2 não emite" do
    company.olist_connection.update!(api_v2_token: nil)
    order(9001)
    claim(1, 9001)
    post "/api/claims/olist_return_invoices", params: { account_id: account.id, claims: [ { claim_id: 1, restock: true } ] }, headers: auth_headers(admin), as: :json
    expect(json["results"].first["message"]).to include("token da API v2")
    expect(ReturnInvoiceEmission.count).to eq(0)
  end

  it "kit: venda sozinha leva todos os itens da nota; em carrinho, os componentes do kit desta venda" do
    order(9001, sku: "KIT-SEC-DIF")                 # venda sozinha: a nota traz os componentes
    order(9002, pack: 7002, sku: "KIT-SEC-DIF")     # carrinho com outra venda (escova)
    claim(1, 9001)
    claim(2, 9002)
    create(:olist_product, company: company, sku: "SEC", olist_id: 801, kind: "S", status: "A")
    create(:olist_product, company: company, sku: "KIT-SEC-DIF", olist_id: 900, kind: "K", status: "A",
                           kit_components: [ { "id" => 801, "quantity" => 1 }, { "id" => 802, "sku" => "DIF", "quantity" => 1 } ])
    kit_items = [ { "idProduto" => 801, "codigo" => "SEC", "descricao" => "Secador", "unidade" => "UN", "quantidade" => 1, "valorUnitario" => 90.0, "cfop" => "6108" },
                  { "idProduto" => 802, "codigo" => "DIF", "descricao" => "Difusor", "unidade" => "UN", "quantidade" => 1, "valorUnitario" => 10.0, "cfop" => "6108" } ]
    escova = { "idProduto" => 803, "codigo" => "ESC", "descricao" => "Escova", "unidade" => "UN", "quantidade" => 1, "valorUnitario" => 50.0, "cfop" => "6108" }
    allow(olist).to receive(:invoices).and_return("itens" => [])
    allow(olist).to receive(:invoices).with(tipo: "S", numeroPedidoEcommerce: "9001").and_return("itens" => [ { "id" => 41, "situacao" => "7" } ])
    allow(olist).to receive(:invoices).with(tipo: "S", numeroPedidoEcommerce: "7002").and_return("itens" => [ { "id" => 42, "situacao" => "7" } ])
    allow(olist).to receive(:invoice).with(41).and_return(sale_note(41, items: kit_items))
    allow(olist).to receive(:invoice).with(42).and_return(sale_note(42, items: kit_items + [ escova ]))

    post "/api/claims/olist_return_invoices/preview", params: { account_id: account.id, claim_ids: [ 1, 2 ] }, headers: auth_headers(admin)

    sozinha, carrinho = json["claims"]
    expect(sozinha).to include("ready" => true, "total" => 100.0, "cfop" => "2202")
    expect(sozinha["items"].map { |i| i["codigo"] }).to eq(%w[SEC DIF])
    expect(carrinho).to include("ready" => true, "total" => 100.0)
    expect(carrinho["items"].map { |i| i["codigo"] }).to eq(%w[SEC DIF]) # a escova é da outra venda do carrinho
  end
end
