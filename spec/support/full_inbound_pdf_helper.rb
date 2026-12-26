# PDF parecido com o "Inbound-<n>-preparation-instructions.pdf" do Mercado Livre (envio 85194775 da loja piloto,
# 26/12/2026): cabeçalho com o número do envio e o total; por produto, códigos à esquerda, título embaixo e as unidades
# na coluna da direita. Em alguns produtos o código universal (EAN) cai na linha de baixo, como no arquivo real.
module FullInboundPdfHelper
  ENVIO_85194775 = [
    %w[ABRI31435 LS-GAMAELEGANZA-DIF-220 16], %w[AFLO81362 LS-SCN01-DIF-220 12], %w[CMDC30846 LS-GAMAELEGANZA-DIF-110 12],
    %w[DMDQ80149 LS-SC13-BIV-DIF 60], %w[MNEH81260 LS-BASE-BR18-ADRIANA 6], %w[OZSN20595 LS-SC13-DIF-110 90],
    %w[YQGK80385 LS-BASE-BR34-MARCIA 4], %w[YYTX81646 LS-BASE-BR37-AMANDA 6], %w[NQGR82127 LS-STICK-BR30 2],
    %w[RHBH81874 LS-STICK-BR27 8], %w[JYQT81565 LS-STICK-BR31 6], %w[INPI81819 LS-STICK-BR22 6], %w[CGUD80098 LS-STICK-BR41 8],
    %w[FKTH81717 LS-STICK-BR49 2], %w[RNJC82590 LS-STICK-BR23 6], %w[QDWP81680 LS-STICK-BR39 8], %w[VCRS79770 LS-STICK-BR20 1],
    %w[WWZB81370 LS-STICK-BR03 6], %w[HNHE82002 LS-STICK-BR47 2], %w[FEVS81971 LS-STICK-BR29 6], %w[JYDB82307 LS-STICK-BR36 12],
    %w[AFLO81406 LS-STICK-BR01 1], %w[HLFD81679 LS-STICK-BR19 4], %w[IIBY82143 LS-STICK-BR21 1]
  ].map { |inv, sku, q| [ inv, sku, q.to_i ] }.freeze

  # Como no arquivo real: colunas PRODUTO | UNIDADES | IDENTIFICAÇÃO; as unidades ora na linha do "Código ML:", ora uma
  # linha acima (centralizadas na célula), e o código universal às vezes na linha de baixo. Título começando com número
  # ("12 Copos") para garantir que não vira unidade.
  def full_inbound_pdf(rows = ENVIO_85194775, number: "85194775", total: nil)
    require "prawn"
    Prawn::Fonts::AFM.hide_m17n_warning = true
    total ||= rows.sum(&:last)
    Prawn::Document.new(page_size: "A4", margin: 36) do |pdf|
      pdf.font_size 8
      header = lambda do
        y = pdf.cursor
        pdf.draw_text "PRODUTO", at: [ 0, y - 10 ]
        pdf.draw_text "UNIDADES", at: [ 230, y - 10 ]
        pdf.draw_text "IDENTIFICAÇÃO", at: [ 300, y - 10 ]
        pdf.move_down 24
      end
      pdf.draw_text "Frete ##{number}", at: [ 380, pdf.cursor - 10 ]
      pdf.move_down 16
      pdf.draw_text "Produtos do envio: #{rows.size} | Total de unidades: #{total}", at: [ 300, pdf.cursor - 10 ]
      pdf.move_down 30
      header.call
      rows.each_with_index do |(inv, sku, q), i|
        if pdf.cursor < 90
          pdf.start_new_page
          header.call
        end
        top = pdf.cursor
        ean = (7_890_000_000_000 + i).to_s
        if i.odd?
          pdf.draw_text q.to_s, at: [ 232, top - 2 ]
          pdf.draw_text "Código ML: #{inv} Código universal:", at: [ 0, top - 14 ]
          pdf.draw_text "#{ean} SKU: #{sku}", at: [ 0, top - 26 ]
        else
          pdf.draw_text "Código ML: #{inv} Código universal: #{ean}", at: [ 0, top - 14 ]
          pdf.draw_text q.to_s, at: [ 232, top - 14 ]
          pdf.draw_text "SKU: #{sku}", at: [ 0, top - 26 ]
        end
        pdf.draw_text "Etiquetagem", at: [ 300, top - 14 ]
        pdf.draw_text "obrigatória", at: [ 300, top - 26 ]
        pdf.draw_text "12 Copos Secador Gama #{sku.split('-').last} 2100w", at: [ 0, top - 40 ]
        pdf.draw_text "Íon Preto 220v", at: [ 0, top - 50 ]
        pdf.move_down 72
      end
    end.render
  end
end

RSpec.configure { |c| c.include FullInboundPdfHelper } if defined?(RSpec.configure)
