# "Gerar somente etiqueta de envio" (29/12/2026, pedido do dono). Nas contas com DC-e, o ML devolve no mesmo arquivo a
# etiqueta de cada envio e, logo depois, a DACE (declaração auxiliar da DC-e), que quase nunca é usada. Este serviço tira
# só a DACE e deixa as etiquetas exatamente como vieram (mesmos bytes: código de barras, QR e tamanho não mudam).
#
# ZPL (arquivo real de 9 envios analisado em 29/12/2026): blocos ^XA...^XZ alternando etiqueta e DACE. A etiqueta tem o
# código de barras do envio (^BC ... ^FD>:<nº do envio>); a DACE tem "DACE RESUMIDA" / "Chave de Acesso DC-e" / "chDCe=" e
# nenhum código de barras de envio. PDF: ainda sem arquivo real conferido; uma página só sai se o texto dela tiver a DACE
# e nenhum número de envio pedido.
#
# Segurança: cada envio pedido precisa ter exatamente uma etiqueta e nenhum bloco/página pode ficar sem reconhecer. Se
# algo não bater, devolve o arquivo completo, como veio do ML (status :full_fallback), e a tela avisa.
module Ml
  class LabelSplitter
    Result = Struct.new(:body, :status, keyword_init: true) # status: :label_only, :no_dce ou :full_fallback

    DCE_MARK = /DACE[ _]RESUMIDA|Chave de Acesso DC-?e|chDCe=|DECLARA\S{0,8}O AUXILIAR DE CONTE/i
    BLOCK = /\^XA.*?\^XZ/m
    SHIPMENT_BARCODE = /\^BC[^\^]*\^FD>:(\d{6,})/ # o do nº do envio (Code 128 com ">:"); a etiqueta pode ter outros

    def self.call(body, format:, shipping_ids:)
      new(body, shipping_ids).public_send(format.to_s == "pdf" ? :pdf : :zpl)
    end

    def initialize(body, shipping_ids)
      @body = body.to_s.b
      @expected = Array(shipping_ids).map(&:to_s).sort
    end

    # O ZPL vem num .zip: "Etiqueta de envio.txt" e, junto, "Controle.pdf" (a lista de separação). Somente etiqueta: o .zip
    # é refeito só com o(s) .txt filtrado(s), com os mesmos nomes.
    def zpl
      return zpl_text_result(@body) unless @body.start_with?("PK")

      entries = read_zip(@body)
      texts = entries.select { |name, _| name.downcase.end_with?(".txt", ".zpl") }
      return fallback if texts.empty?

      results = texts.map { |name, text| [ name, zpl_text(text) ] }
      return fallback if results.any? { |_, r| r.nil? }

      found = results.flat_map { |_, r| r[:labels] }.sort
      return fallback unless found == @expected
      return Result.new(body: @body, status: :no_dce) if results.sum { |_, r| r[:removed] }.zero? && entries.size == texts.size

      Result.new(body: write_zip(results.map { |name, r| [ name, r[:text] ] }), status: :label_only)
    end

    # PDF (arquivo real de 1 envio analisado em 29/12/2026): A4 paisagem com painéis lado a lado (~256 x 422 pt, borda
    # desenhada como retângulo), etiqueta, DACE, etiqueta... e, no fim, uma página A4 retrato com a lista de separação.
    # Somente etiqueta: cada painel de etiqueta vira um Form XObject (vetor, recortado pela borda, escala 100%) e as
    # etiquetas são remontadas em páginas iguais às originais, até uma por coluna. DACE e lista de separação saem.
    def pdf
      require "combine_pdf"
      reader = PDF::Reader.new(StringIO.new(@body))
      pages = reader.pages.map { |page| pdf_page(page) }
      return fallback if pages.empty? || pages.any?(&:nil?)

      labels = pages.flat_map { |p| p[:panels].select { |x| x[:kind] == :label } }
      return fallback unless labels.map { |x| x[:id] }.sort == @expected
      return Result.new(body: @body, status: :no_dce) if pages.none? { |p| p[:panels].any? { |x| x[:kind] == :dce } } && pages.none? { |p| p[:picking] }

      Result.new(body: pdf_relayout(pages, labels), status: :label_only)
    rescue StandardError => e
      Rails.logger.warn("[LabelSplitter] PDF não separado: #{e.class}: #{e.message}")
      fallback
    end

    private

    def fallback = Result.new(body: @body, status: :full_fallback)

    def zpl_text_result(text)
      r = zpl_text(text)
      return fallback unless r && r[:labels].sort == @expected
      return Result.new(body: @body, status: :no_dce) if r[:removed].zero?

      Result.new(body: r[:text], status: :label_only)
    end

    # => { text:, labels: [nºs de envio], removed: } ou nil se houver bloco que não é etiqueta nem DACE.
    def zpl_text(text)
      text = text.b
      out = +"".b
      labels = []
      removed = 0
      pos = 0
      skip_gap = false
      text.scan(BLOCK) do
        m = Regexp.last_match
        gap = text[pos...m.begin(0)]
        return nil unless gap.strip.empty?

        block = m[0]
        ids = block.scan(SHIPMENT_BARCODE).flatten
        if ids.size == 1 && !block.match?(DCE_MARK)
          out << gap unless skip_gap && out.empty?
          out << block
          labels << ids.first
          skip_gap = false
        elsif ids.empty? && block.match?(DCE_MARK)
          removed += 1
          skip_gap = out.empty? # sem etiqueta antes: o espaço depois da DACE some junto
        else
          return nil
        end
        pos = m.end(0)
      end
      return nil if labels.empty?

      out << text[pos..] if pos < text.size
      { text: out, labels: labels, removed: removed }
    end

    PANEL_W = (235..280)
    PANEL_H = (395..445)
    PICKING = /Despache a sua venda|Identifica\S{0,4}o\s*Produto|lista de separa/i

    # => { index:, mediabox:, panels: [{ rect:, kind: :label|:dce, id: }], picking: } ou nil (página que não reconheço).
    def pdf_page(page)
      return nil unless page.attributes[:Rotate].to_i.zero?

      content = page.raw_content.to_s
      return nil if top_level_cm?(content)

      runs = page.runs
      rects = panel_rects(content)
      if rects.empty?
        text = runs.map(&:text).join(" ")
        return nil unless text.match?(PICKING) && !text.match?(DCE_MARK)

        return { index: page.number - 1, mediabox: page.attributes[:MediaBox], panels: [], picking: true, content: content }
      end

      panels = rects.map { |rect| { rect: rect, runs: runs.select { |r| inside?(rect, r) } } }
      return nil if runs.any? { |r| r.text.strip.present? && panels.none? { |x| x[:runs].include?(r) } }

      panels.each do |panel|
        text = panel[:runs].map(&:text).join(" ")
        flat = text.gsub(/\s+/, "")
        ids = @expected.select { |id| flat.include?(id) }
        dce = text.match?(DCE_MARK)
        panel[:kind], panel[:id] =
          if ids.size == 1 && !dce && text.match?(/Envio|Despachar|Pack/i) then [ :label, ids.first ]
          elsif ids.empty? && dce then [ :dce, nil ]
          else [ :unknown, nil ]
          end
      end
      return nil if panels.any? { |x| x[:kind] == :unknown }

      { index: page.number - 1, mediabox: page.attributes[:MediaBox], panels: panels, picking: false, content: content }
    end

    # Retângulos do tamanho de um painel (a borda); de vários quase iguais na mesma coluna fica o maior (a borda de fora).
    def panel_rects(content)
      found = content.scan(/(-?[\d.]+)\s+(-?[\d.]+)\s+(-?[\d.]+)\s+(-?[\d.]+)\s+re\b/).map { |v| v.map(&:to_f) }
                     .select { |_, _, w, h| PANEL_W.cover?(w) && PANEL_H.cover?(h) }
      found.group_by { |x, y, _, _| [ (x / 6).round, (y / 6).round ] }.values.map { |list| list.max_by { |_, _, w, h| w * h } }
           .then { |list| list.reject { |a| list.any? { |b| !b.equal?(a) && b[0] <= a[0] && b[1] <= a[1] && b[0] + b[2] >= a[0] + a[2] && b[1] + b[3] >= a[1] + a[3] && b[2] * b[3] > a[2] * a[3] } } }
           .sort_by { |x, y, _, _| [ -y.round, x ] }
    end

    def inside?(rect, run)
      x, y, w, h = rect
      run.x >= x - 2 && run.x <= x + w + 2 && run.y >= y - 2 && run.y <= y + h + 2
    end

    # Uma transformação fora de q...Q mudaria a posição de tudo: aí não confio nas coordenadas.
    def top_level_cm?(content)
      depth = 0
      content.scan(/\((?:\\.|[^\\)])*\)|\S+/) do |token|
        case token
        when "q" then depth += 1
        when "Q" then depth -= 1
        when "cm" then return true if depth <= 0
        end
      end
      false
    end

    def pdf_relayout(pages, labels)
      source = CombinePDF.parse(@body)
      raise "páginas diferentes" unless source.pages.size == pages.size

      columns = pages.flat_map { |p| p[:panels].map { |x| x[:rect][0] } }.sort.chunk_while { |a, b| b - a < 6 }.map(&:first)
      raise "uma coluna só" if columns.size < 2

      step = columns[1] - columns[0]
      sample = pages.find { |p| p[:panels].any? }
      width = sample[:mediabox][2].to_f
      panel_w = labels.map { |x| x[:rect][2] }.max
      slots = (0..10).map { |k| columns[0] + (k * step) }.select { |x| x + panel_w <= width + 1 }
      out = CombinePDF.new
      expected = []
      labels.each_slice(slots.size).each_with_index do |group, n|
        target = CombinePDF.create_page(sample[:mediabox].map(&:to_f))
        xobjects = {}
        ops = +""
        group.each_with_index do |label, k|
          page = pages.find { |p| p[:panels].include?(label) }
          x, y, w, h = label[:rect]
          form = { Type: :XObject, Subtype: :Form, BBox: [ x - 1, y - 1, x + w + 1, y + h + 1 ],
                   Resources: source.pages[page[:index]].resources,
                   # O comentário deixa cada conteúdo único: o combine_pdf junta streams iguais, e duas etiquetas da mesma
                   # página de origem virariam a mesma (com a BBox de uma só).
                   raw_stream_content: "% envio #{label[:id]}\n#{page[:content]}" }
          name = :"Etiqueta#{n}_#{k}"
          xobjects[name] = { is_reference_only: true, referenced_object: form }
          ops << "q 1 0 0 1 #{format('%.4f', slots[k] - x)} 0 cm /#{name} Do Q\n"
        end
        target[:Resources] = { XObject: xobjects }
        target.send(:insert_content, ops)
        out << target
        expected << group.map { |l| [ l[:rect].map { |v| v.round(2) }, slots[group.index(l)] ] }
      end
      pdf = out.to_pdf
      raise "conferência do PDF montado falhou" unless relayout_ok?(pdf, expected)

      pdf
    end

    # Relê o PDF montado: cada página tem as etiquetas certas, cada uma com a borda (BBox) da sua etiqueta de origem.
    def relayout_ok?(pdf, expected)
      pages = PDF::Reader.new(StringIO.new(pdf)).pages
      return false unless pages.size == expected.size

      pages.zip(expected).all? do |page, list|
        placed = page.raw_content.scan(%r{1 0 0 1 (-?[\d.]+) 0 cm /(\S+) Do}).map do |dx, name|
          x0, y0, x1, y1 = page.xobjects[name.to_sym].hash[:BBox]
          [ [ x0 + 1, y0 + 1, x1 - x0 - 2, y1 - y0 - 2 ].map { |v| v.round(2) }, (x0 + 1 + dx.to_f).round(2) ]
        end
        placed == list.map { |rect, slot| [ rect, slot.round(2) ] }
      end
    end

    def read_zip(data)
      require "zip"
      entries = []
      Zip::File.open_buffer(StringIO.new(data)) do |zip|
        zip.each { |entry| entries << [ entry.name, entry.get_input_stream.read.to_s ] if entry.file? }
      end
      entries
    rescue Zip::Error => e
      Rails.logger.warn("[LabelSplitter] .zip não lido: #{e.class}: #{e.message}")
      []
    end

    def write_zip(entries)
      require "zip"
      Zip::OutputStream.write_buffer do |zip|
        entries.each do |name, text|
          zip.put_next_entry(name)
          zip.write(text)
        end
      end.string
    end
  end
end
