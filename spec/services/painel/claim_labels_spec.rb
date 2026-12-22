require "rails_helper"

# Reclamações (21/12/2026): os códigos do ML viram texto em português; nunca aparece o código cru sozinho.
RSpec.describe Painel::ClaimLabels do
  it "histórico, ações e resolução como no caso #5639866432" do
    expect(described_class.history("stage" => "dispute", "status" => "opened", "change_by" => "complainant")).to eq("Mediação aberta pelo comprador")
    expect(described_class.history("stage" => "recontact", "status" => "opened", "change_by" => "respondent")).to eq("Recontato aberto por você")
    expect(described_class.history("stage" => "claim", "status" => "closed", "change_by" => "mediator")).to eq("Reclamação encerrada pelo Mercado Livre")
    expect(described_class.action("action_name" => "generate_replace", "player_role" => "complainant")).to eq("Comprador pediu a troca do produto")
    expect(described_class.action("action_name" => "open_dispute", "player_role" => "complainant")).to eq("Comprador abriu a mediação")
    expect(described_class.action("action_name" => "algo_novo_do_ml", "player_role" => "mediator")).to eq("Mercado Livre fez: algo novo do ml")
    expect(described_class.resolution_status("rejected")).to eq("recusada")
    expect(described_class.by("complainant")).to eq("pelo comprador")
    expect(described_class.close_reason("no_bpp")).to eq("Sem direito à Compra Garantida")
    expect(described_class.close_reason("motivo_novo")).to eq("Motivo novo")
  end

  it "devolução em linhas legíveis, com destino, rastreio e dinheiro" do
    d = { "status" => "label_generated", "subtype" => "return_total", "status_money" => "retained", "refund_at" => "delivered",
          "orders" => [ { "item_id" => "MLB1", "variation_id" => nil, "total_quantity" => "1.0", "return_quantity" => "1.0" } ],
          "shipments" => [ { "type" => "return", "status" => "ready_to_ship", "tracking_number" => "BR123",
                             "destination" => { "name" => "seller_address", "shipping_address" => { "city" => { "name" => "Palhoça" }, "state" => { "id" => "BR-SC" } } } } ],
          "date_created" => "2026-12-21T10:45:00Z" }
    lines = described_class.devolution(d).map { |l| [ l[:label], l[:value] || l[:date] ] }.to_h
    expect(lines).to eq("Situação" => "Etiqueta gerada: aguardando o comprador postar", "Tipo" => "Devolução total",
                        "Produto" => "MLB1 · devolve 1 de 1", "Dinheiro" => "Retido pelo Mercado Livre (reembolso quando o produto chegar)",
                        "Envio da devolução" => "Pronta para postar · para o seu endereço em Palhoça/SC · rastreio BR123", "Aberta em" => "2026-12-21T10:45:00Z")
    expect(described_class.devolution(nil)).to eq([])
  end

  it "evidências e partes que o ML não devolveu" do
    e = { "type" => "returns_evidence", "attachments" => [ { "original_filename" => "foto.jpg" } ] }
    expect(described_class.evidence(e)).to eq("Prova da devolução: 1 anexo (foto.jpg)")
    expect(described_class.evidence("type" => "shipping_evidence", "attachments" => [], "shipping_company_name" => "Correios", "tracking_number" => "X1")).to eq("Comprovante de envio: Correios · rastreio X1")
    expect(described_class.part("devolution")).to eq("a devolução")
  end
end
