require "rails_helper"
require "zip"
require "prawn"
require "combine_pdf"

# "Gerar somente etiqueta de envio" (29/12/2026). Arquivos fictícios no formato do ML: no ZPL, blocos ^XA...^XZ alternando
# etiqueta (código de barras do envio) e DACE (declaração auxiliar da DC-e).
RSpec.describe Ml::LabelSplitter do
  def label(id, extra = "")
    "^XA\n^MCY\n^CI28\n^LH5,15\n^FX  HEADER  ^FS\n^FX Logo_Meli ^FS\n^FO10,10^GFA,8,8,1,FFFF0000FFFF0000^FS\n" \
      "^FX  Shipment_Number_Bar_Code  ^FS\n^FO100,200^BY3,,0^BCN,160,N,N,N^FD>:#{id}^FS\n^FO20,400^A0N,24,24^FDNF: ^FS#{extra}\n^XZ"
  end

  def dace(key = "4" * 44)
    "^XA\n^CI28\n^MCY\n^FO20,20^A0N,22,22^FH^FDDACE RESUMIDA - DECLARA_C3_87AO AUXILIAR DE CONTE_C3_9ADO ELETRONICA^FS\n" \
      "^FO20,60^A0N,20,20^FDChave de Acesso DC-e^FS\n^FO20,90^BY2,2,0^BQN,2,5^FDLA,https://exemplo.test/dce/qrcode?chDCe=#{key}^FS\n^XZ"
  end

  def zip(files)
    Zip::OutputStream.write_buffer { |z| files.each { |name, text| z.put_next_entry(name); z.write(text) } }.string
  end

  def unzip(data)
    out = {}
    Zip::InputStream.open(StringIO.new(data)) { |io| while (e = io.get_next_entry) do out[e.name] = io.read end }
    out
  end

  let(:ids) { %w[11111111111 22222222222 33333333333] }

  describe "ZPL" do
    it "tira só os blocos da DACE e deixa as etiquetas com os mesmos bytes, no mesmo .zip" do
      text = ids.map { |id| "#{label(id)}\n#{dace}" }.join("\n") + "\n"
      result = described_class.call(zip("Etiqueta de envio.txt" => text), format: "zpl", shipping_ids: ids.map(&:to_i))

      expect(result.status).to eq(:label_only)
      files = unzip(result.body)
      expect(files.keys).to eq([ "Etiqueta de envio.txt" ])
      out = files["Etiqueta de envio.txt"]
      expect(out).to eq(ids.map { |id| label(id) }.join("\n") + "\n")
      expect(out).not_to include("DACE")
      expect(out.scan("^XA").size).to eq(3)
    end

    it "arquivo sem DACE volta como veio" do
      body = zip("e.txt" => ids.map { |id| label(id) }.join("\n"))
      result = described_class.call(body, format: "zpl", shipping_ids: ids)
      expect(result.status).to eq(:no_dce)
      expect(result.body).to eq(body.b)
    end

    it "falta a etiqueta de um envio: entrega o arquivo completo" do
      body = zip("e.txt" => "#{label(ids[0])}\n#{dace}\n#{label(ids[1])}\n#{dace}")
      result = described_class.call(body, format: "zpl", shipping_ids: ids)
      expect(result.status).to eq(:full_fallback)
      expect(result.body).to eq(body.b)
    end

    it "etiqueta repetida ou envio que não foi pedido: entrega o completo" do
      dup = zip("e.txt" => [ label(ids[0]), dace, label(ids[0]), dace ].join("\n"))
      expect(described_class.call(dup, format: "zpl", shipping_ids: [ ids[0] ]).status).to eq(:full_fallback)
      other = zip("e.txt" => [ label("99999999999"), dace ].join("\n"))
      expect(described_class.call(other, format: "zpl", shipping_ids: [ ids[0] ]).status).to eq(:full_fallback)
    end

    it "bloco que não é etiqueta nem DACE, ou etiqueta com a DACE dentro: entrega o completo" do
      strange = zip("e.txt" => [ label(ids[0]), "^XA\n^FO10,10^FDOutro documento^FS\n^XZ" ].join("\n"))
      expect(described_class.call(strange, format: "zpl", shipping_ids: [ ids[0] ]).status).to eq(:full_fallback)
      mixed = zip("e.txt" => label(ids[0], "\n^FDChave de Acesso DC-e^FS"))
      expect(described_class.call(mixed, format: "zpl", shipping_ids: [ ids[0] ]).status).to eq(:full_fallback)
    end

    it "zip quebrado ou vazio: entrega o completo" do
      expect(described_class.call("PKnão é zip", format: "zpl", shipping_ids: ids).status).to eq(:full_fallback)
    end
  end

  describe "PDF" do
    # Como o PDF real (29/12/2026): A4 paisagem, painéis de 255 x 421 pt com borda, até 3 por página (etiqueta, DACE,
    # etiqueta...), e no fim a página A4 retrato com a lista de separação.
    COLS = [ 31.18, 295.37, 559.56 ].freeze

    def panel_pdf(panels, picking: true)
      Prawn::Document.new(page_size: "A4", page_layout: :landscape, margin: 0) do |doc|
        panels.each_slice(3).each_with_index do |row, n|
          doc.start_new_page unless n.zero?
          row.each_with_index do |(kind, id), col|
            x = COLS[col]
            doc.stroke_rectangle [ x, 566.9 ], 255.69, 421.51
            if kind == :label
              doc.draw_text "Envio: #{id}", at: [ x + 40, 520 ]
              doc.draw_text "Despachar: segunda 28/dec", at: [ x + 40, 490 ]
              doc.fill_rectangle [ x + 70, 470 ], 120, 40 # "código de barras"
            elsif kind == :both
              doc.draw_text "Envio: #{id}", at: [ x + 40, 520 ]
              doc.draw_text "DACE RESUMIDA - DECLARACAO AUXILIAR", at: [ x + 20, 500 ]
            else
              doc.draw_text "DACE RESUMIDA - DECLARACAO AUXILIAR DE CONTEUDO", at: [ x + 20, 550 ]
              doc.draw_text "Chave de Acesso DC-e", at: [ x + 60, 180 ]
            end
          end
        end
        if picking
          doc.start_new_page(size: "A4", layout: :portrait)
          doc.draw_text "Despache a sua venda o quanto antes.", at: [ 28, 776 ]
        end
      end.render
    end

    def read(body) = PDF::Reader.new(StringIO.new(body))

    # O que aparece impresso em cada etiqueta da página: o Form XObject é recortado pela BBox (o resto do conteúdo da
    # página de origem fica invisível), então só conta o texto de dentro dela. Cada etiqueta é lida sozinha, numa página
    # só com ela. => [{ x:, y:, w:, h:, text:, subtype: }]
    def placements(page, combined_page)
      page.raw_content.scan(%r{1 0 0 1 (-?[\d.]+) (-?[\d.]+) cm /(\S+) Do}).map do |dx, dy, name|
        stream = page.xobjects[name.to_sym]
        x0, y0, x1, y1 = stream.hash[:BBox]
        alone = CombinePDF.create_page(page.attributes[:MediaBox])
        alone[:Resources] = { XObject: { name.to_sym => combined_page.resources[:XObject][name.to_sym] } }
        alone.send(:insert_content, "q 1 0 0 1 #{dx} #{dy} cm /#{name} Do Q")
        doc = CombinePDF.new
        doc << alone
        runs = read(doc.to_pdf).pages.first.runs
        dx = dx.to_f
        dy = dy.to_f
        text = runs.select { |r| r.x.between?(x0 + dx, x1 + dx) && r.y.between?(y0 + dy, y1 + dy) }.map(&:text).join(" ")
        { x: (x0 + 1 + dx).round(1), y: (y0 + 1 + dy).round(1), w: (x1 - x0 - 2).round(1), h: (y1 - y0 - 2).round(1), text: text,
          subtype: stream.hash[:Subtype] }
      end
    end

    def shown(body) = read(body).pages.zip(CombinePDF.parse(body).pages).map { |p, c| placements(p, c) }

    it "tira a DACE e a lista de separação e junta as etiquetas, até 3 por página, no mesmo tamanho" do
      # 3 envios: página 1 = etiqueta, DACE, etiqueta; página 2 = DACE, etiqueta, DACE (etiqueta no fim de uma página e a
      # DACE dela no começo da outra).
      body = panel_pdf(ids.flat_map { |id| [ [ :label, id ], [ :dce ] ] })
      result = described_class.call(body, format: "pdf", shipping_ids: ids)

      expect(result.status).to eq(:label_only)
      pdf = read(result.body)
      expect(pdf.pages.size).to eq(1)
      page = pdf.pages.first
      expect(page.attributes[:MediaBox].map(&:round)).to eq([ 0, 0, 842, 595 ])
      shown = shown(result.body).first
      expect(shown.map { |p| p[:text][/Envio: (\d+)/, 1] }).to eq(ids)
      expect(shown.map { |p| p[:text] }.join).not_to match(/DACE|Chave de Acesso|Despache a sua venda/)
      expect(shown.map { |p| p[:x] }).to eq(COLS.map { |x| x.round(1) }) # uma por coluna
      expect(shown.map { |p| [ p[:y], p[:w], p[:h] ] }.uniq).to eq([ [ 145.4, 255.7, 421.5 ] ]) # mesmo lugar e tamanho (100%)
      expect(shown.map { |p| p[:subtype] }).to all(eq(:Form)) # vetor, não imagem
    end

    it "4 envios: 2 páginas (3 + 1)" do
      four = ids + [ "44444444444" ]
      result = described_class.call(panel_pdf(four.flat_map { |id| [ [ :label, id ], [ :dce ] ] }), format: "pdf", shipping_ids: four)
      expect(result.status).to eq(:label_only)
      expect(shown(result.body).map { |list| list.map { |x| x[:text][/Envio: (\d+)/, 1] } }).to eq([ ids, [ "44444444444" ] ])
    end

    it "etiqueta e DACE no mesmo painel, envio sem etiqueta ou texto fora dos painéis: entrega o completo" do
      same = panel_pdf([ [ :both, ids[0] ], [ :dce ] ])
      expect(described_class.call(same, format: "pdf", shipping_ids: [ ids[0] ]).body).to eq(same.b)
      expect(described_class.call(same, format: "pdf", shipping_ids: [ ids[0] ]).status).to eq(:full_fallback)

      missing = panel_pdf([ [ :label, ids[0] ], [ :dce ] ])
      expect(described_class.call(missing, format: "pdf", shipping_ids: ids.first(2)).status).to eq(:full_fallback)

      outside = Prawn::Document.new(page_size: "A4", page_layout: :landscape, margin: 0) do |doc|
        doc.stroke_rectangle [ 31.18, 566.9 ], 255.69, 421.51
        doc.draw_text "Envio: #{ids[0]} Despachar", at: [ 70, 520 ]
        doc.draw_text "Outro aviso fora do painel", at: [ 600, 100 ]
      end.render
      expect(described_class.call(outside, format: "pdf", shipping_ids: [ ids[0] ]).status).to eq(:full_fallback)
    end

    it "página sem painel que não é a lista de separação, ou PDF quebrado: entrega o completo" do
      plain = Prawn::Document.new { |doc| doc.text "Envio: #{ids[0]}" }.render
      expect(described_class.call(plain, format: "pdf", shipping_ids: [ ids[0] ]).status).to eq(:full_fallback)
      expect(described_class.call("%PDF-quebrado", format: "pdf", shipping_ids: ids).status).to eq(:full_fallback)
    end
  end

  it "ZPL num .zip com a lista de separação (Controle.pdf): sai só o .txt das etiquetas" do
    body = zip("Etiqueta de envio.txt" => "#{label(ids[0])}\n#{dace}\n", "Controle.pdf" => "%PDF-1.4 lista")
    result = described_class.call(body, format: "zpl", shipping_ids: [ ids[0] ])
    expect(result.status).to eq(:label_only)
    expect(unzip(result.body)).to eq("Etiqueta de envio.txt" => "#{label(ids[0])}\n")
  end
end
