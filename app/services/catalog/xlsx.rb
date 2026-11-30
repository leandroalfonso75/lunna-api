# Planilha .xlsx sem dependência nova (30/11/2026): escreve e lê o básico de que o Lunna precisa — abas com texto e
# números, cabeçalho em negrito, colunas só de referência em cinza, largura das colunas e lista suspensa. O .xlsx é um
# zip de XMLs; o zip é montado aqui com Zlib (deflate) e lido do mesmo jeito (diretório central + inflate).
require "zlib"

module Catalog
  module Xlsx
    class Error < StandardError; end

    STYLE_HEADER = 1
    STYLE_REFERENCE = 2
    STYLE_WRAP = 3

    module_function

    # sheets: [{ name:, rows: [[valor, ...]], widths: [n, ...], styles: { [linha, coluna] => estilo } ou proc(linha, coluna),
    #            header: true, lists: [{ col: índice, values: [...], from: 2, to: 500 }] }]
    def write(sheets)
      files = {
        "[Content_Types].xml" => content_types(sheets.size),
        "_rels/.rels" => %(<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>),
        "xl/workbook.xml" => workbook(sheets),
        "xl/_rels/workbook.xml.rels" => workbook_rels(sheets.size),
        "xl/styles.xml" => styles
      }
      sheets.each_with_index { |s, i| files["xl/worksheets/sheet#{i + 1}.xml"] = sheet_xml(s) }
      zip(files)
    end

    # => [[linhas da 1ª aba como texto]] (células vazias = "")
    def read(bytes)
      entries = unzip(bytes)
      shared = parse_shared(entries["xl/sharedStrings.xml"])
      sheet = entries["xl/worksheets/sheet1.xml"] || entries.find { |k, _| k.start_with?("xl/worksheets/sheet") }&.last
      raise Error, "planilha sem abas" unless sheet

      doc = Nokogiri::XML(sheet)
      doc.remove_namespaces!
      rows = []
      doc.xpath("//sheetData/row").each do |row|
        r = row["r"].to_i - 1
        cells = []
        row.xpath("c").each do |c|
          col = col_index(c["r"].to_s[/[A-Z]+/])
          cells[col] = cell_value(c, shared)
        end
        rows[r] = cells.map { |v| v.to_s }
      end
      width = rows.compact.map(&:size).max.to_i
      rows.map { |r| (r || []).fill("", (r || []).size...width) }
    rescue Zlib::Error, Nokogiri::XML::SyntaxError => e
      raise Error, "arquivo .xlsx inválido (#{e.class})"
    end

    def col_name(i)
      s = +""
      i += 1
      while i.positive?
        i, rem = (i - 1).divmod(26)
        s.prepend((65 + rem).chr)
      end
      s
    end

    def col_index(name) = name.to_s.chars.reduce(0) { |acc, ch| acc * 26 + (ch.ord - 64) } - 1

    def esc(v) = v.to_s.encode(xml: :text).gsub(/[\u0000-\u0008\u000B\u000C\u000E-\u001F]/, "")

    def sheet_xml(s)
      rows = s[:rows]
      widths = Array(s[:widths])
      cols = widths.each_with_index.map { |w, i| %(<col min="#{i + 1}" max="#{i + 1}" width="#{w}" customWidth="1"/>) }.join
      data = rows.each_with_index.map do |row, r|
        cells = row.each_with_index.map do |v, c|
          ref = "#{col_name(c)}#{r + 1}"
          st = style_for(s, r, c)
          st_attr = st ? %( s="#{st}") : ""
          if v.is_a?(Numeric)
            %(<c r="#{ref}"#{st_attr}><v>#{v}</v></c>)
          elsif v.nil? || v == ""
            st ? %(<c r="#{ref}"#{st_attr}/>) : ""
          else
            %(<c r="#{ref}" t="inlineStr"#{st_attr}><is><t xml:space="preserve">#{esc(v)}</t></is></c>)
          end
        end.join
        %(<row r="#{r + 1}">#{cells}</row>)
      end.join
      freeze = s[:header] ? %(<sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>) : ""
      lists = Array(s[:lists]).map do |l|
        range = "#{col_name(l[:col])}#{l[:from] || 2}:#{col_name(l[:col])}#{l[:to] || 1000}"
        %(<dataValidation type="list" allowBlank="1" showErrorMessage="1" sqref="#{range}"><formula1>"#{l[:values].map { |x| esc(x) }.join(',')}"</formula1></dataValidation>)
      end
      validations = lists.any? ? %(<dataValidations count="#{lists.size}">#{lists.join}</dataValidations>) : ""
      %(<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">#{freeze}#{cols.present? ? "<cols>#{cols}</cols>" : ''}<sheetData>#{data}</sheetData>#{validations}</worksheet>)
    end

    def style_for(s, r, c)
      return STYLE_HEADER if s[:header] && r.zero?

      st = s[:styles]
      st.respond_to?(:call) ? st.call(r, c) : st.to_h[[ r, c ]]
    end

    def content_types(n)
      sheets = (1..n).map { |i| %(<Override PartName="/xl/worksheets/sheet#{i}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>) }.join
      %(<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>#{sheets}</Types>)
    end

    def workbook(sheets)
      list = sheets.each_with_index.map { |s, i| %(<sheet name="#{esc(s[:name].to_s.first(31))}" sheetId="#{i + 1}" r:id="rId#{i + 1}"/>) }.join
      %(<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>#{list}</sheets></workbook>)
    end

    def workbook_rels(n)
      rels = (1..n).map { |i| %(<Relationship Id="rId#{i}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet#{i}.xml"/>) }.join
      rels += %(<Relationship Id="rId#{n + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>)
      %(<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">#{rels}</Relationships>)
    end

    # 0 normal · 1 cabeçalho (negrito, fundo amarelo claro) · 2 referência (cinza) · 3 texto com quebra
    def styles
      %(<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">) +
        %(<fonts count="3"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><name val="Calibri"/></font><font><sz val="11"/><color rgb="FF6B7280"/><name val="Calibri"/></font></fonts>) +
        %(<fills count="4"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FFFFF6B3"/><bgColor indexed="64"/></patternFill></fill><fill><patternFill patternType="solid"><fgColor rgb="FFF1F2F4"/><bgColor indexed="64"/></patternFill></fill></fills>) +
        %(<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>) +
        %(<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>) +
        %(<cellXfs count="4"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1"/><xf numFmtId="0" fontId="2" fillId="3" borderId="0" xfId="0" applyFont="1" applyFill="1"/><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0" applyAlignment="1"><alignment wrapText="1" vertical="top"/></xf></cellXfs>) +
        %(</styleSheet>)
    end

    def parse_shared(xml)
      return [] if xml.nil?

      doc = Nokogiri::XML(xml)
      doc.remove_namespaces!
      doc.xpath("//si").map { |si| si.xpath(".//t").map(&:text).join }
    end

    def cell_value(c, shared)
      case c["t"]
      when "s" then shared[c.at_xpath("v")&.text.to_i].to_s
      when "inlineStr" then c.xpath(".//t").map(&:text).join
      when "b" then c.at_xpath("v")&.text == "1" ? "TRUE" : "FALSE"
      else
        v = c.at_xpath("v")&.text.to_s
        # números inteiros grandes (EAN) vêm como 7.89e+12 em algumas planilhas: volta ao inteiro
        v.match?(/\A-?\d+(\.\d+)?[eE][+-]?\d+\z/) ? BigDecimal(v).to_i.to_s : v
      end
    end

    # ----- zip (método deflate) -----
    def zip(files)
      out = +"".b
      central = +"".b
      files.each do |name, content|
        data = content.to_s.b
        crc = Zlib.crc32(data)
        deflated = Zlib::Deflate.new(Zlib::DEFAULT_COMPRESSION, -Zlib::MAX_WBITS).then { |z| z.deflate(data, Zlib::FINISH).tap { z.close } }
        offset = out.bytesize
        fname = name.b
        out << [ 0x04034b50, 20, 0x0800, 8, 0, 0x21, crc, deflated.bytesize, data.bytesize, fname.bytesize, 0 ].pack("VvvvvvVVVvv") << fname << deflated
        central << [ 0x02014b50, 20, 20, 0x0800, 8, 0, 0x21, crc, deflated.bytesize, data.bytesize, fname.bytesize, 0, 0, 0, 0, 0, offset ].pack("VvvvvvvVVVvvvvvVV") << fname
      end
      cd_offset = out.bytesize
      out << central << [ 0x06054b50, 0, 0, files.size, files.size, central.bytesize, cd_offset, 0 ].pack("VvvvvVVv")
      out
    end

    def unzip(bytes)
      b = bytes.to_s.b
      eocd = b.rindex([ 0x06054b50 ].pack("V"))
      raise Error, "o arquivo não é uma planilha .xlsx" unless eocd

      count, _size, offset = b[eocd + 10, 10].unpack("vVV")
      entries = {}
      pos = offset
      count.times do
        sig, _vm, _vn, _flags, method, _t, _d, _crc, csize, _usize, nlen, xlen, clen, _disk, _ia, _ea, local = b[pos, 46].unpack("VvvvvvvVVVvvvvvVV")
        raise Error, "zip inválido" unless sig == 0x02014b50

        name = b[pos + 46, nlen].force_encoding("UTF-8")
        lnlen, lxlen = b[local + 26, 4].unpack("vv")
        raw = b[local + 30 + lnlen + lxlen, csize]
        entries[name] = method == 8 ? Zlib::Inflate.new(-Zlib::MAX_WBITS).then { |z| z.inflate(raw).tap { z.close } } : raw
        pos += 46 + nlen + xlen + clen
      end
      entries.transform_values { |v| v.force_encoding("UTF-8") }
    end
  end
end
