# Lê o PDF do envio ao Full gerado pelo Mercado Livre na página do envio ("Inbound-<n>-preparation-instructions.pdf";
# 26/12/2026, pedido do dono): número do envio ("Frete #85194775"), total de unidades e, por produto, o Código ML
# (inventory_id), o código universal (EAN), o SKU, o título e as unidades. A chave é o Código ML; o SKU é o apoio.
# Devolve a prévia com o anúncio da conta de cada produto; não grava nada.
module Ml
  class FullInboundPdf
    Error = Class.new(StandardError)
    CODE = /C[óo]digo\s+ML:\s*([A-Z0-9]{5,})/

    def self.call(account, io) = new(account).call(io)

    def self.text_of(io)
      PDF::Reader.new(io).pages.map(&:text).join("\n")
    rescue PDF::Reader::MalformedPDFError, PDF::Reader::UnsupportedFeatureError, ArgumentError => e
      raise Error, "Não deu para ler esse PDF (#{e.message.to_s.truncate(80)})."
    end

    def initialize(account)
      @account = account
    end

    def call(io)
      parse(self.class.text_of(io))
    end

    def parse(text)
      reference = text[/Frete\s*#\s*(\d+)/, 1]
      total = text[/Total\s+de\s+unidades:\s*(\d+)/, 1]&.to_i
      count = text[/Produtos\s+do\s+envio:\s*(\d+)/, 1]&.to_i
      lines = products(text.lines.map(&:chomp))
      raise Error, "Esse PDF não parece ser o arquivo de produtos de um envio ao Full do Mercado Livre." if reference.blank? || lines.empty?

      matched = match(lines)
      sum = lines.sum { |l| l[:quantity].to_i }
      dup = @account.ml_full_inbounds.where(reference: reference).where.not(status: "cancelado").first
      { reference: reference, total: total, products: count, sum: sum, total_ok: total.nil? || total == sum,
        already: dup&.as_json, lines: matched }
    end

    private

    # O texto sai do PDF com as colunas no lugar (PRODUTO | UNIDADES | IDENTIFICAÇÃO | INSTRUÇÕES). As unidades de um
    # produto ficam na coluna UNIDADES, na linha do "Código ML:" ou uma linha acima/abaixo (o PDF centraliza na célula).
    def products(rows)
      col = nil
      starts = []
      numbers = []
      rows.each_with_index do |line, i|
        if (h = line.index("UNIDADES")) && line.include?("PRODUTO")
          col = h
          next
        end
        starts << [ i, col ] if line.match?(CODE)
        next unless col

        line.to_enum(:scan, /(?<=\A|\s)(\d{1,5})(?=\s|\z)/).each do
          m = Regexp.last_match
          numbers << [ i, m[1].to_i ] if (m.begin(1) - col).abs <= 6
        end
      end
      used = {}
      starts.each_with_index.map do |(i, c), k|
        nxt = starts[k + 1]&.first || rows.size
        block = rows[i...nxt]
        head = block.first(3).join(" ")
        num = c && numbers.reject { |n| used[n] }.select { |ln, _| (ln - i).between?(-3, 2) && (k.zero? || ln > starts[k - 1].first + 1) }
                          .min_by { |ln, _| [ (ln - i).abs, ln < i ? 1 : 0 ] }
        used[num] = true if num
        { inventory_id: head[CODE, 1], ean: head[/C[óo]digo\s+universal:\s*(\d{8,14})/, 1], sku: head[/SKU:[ \t]*(\S+)/, 1],
          quantity: num&.last, title: title(block, c) }
      end
    end

    # título: o texto da coluna PRODUTO depois dos códigos
    def title(block, col)
      left = block.map { |l| (col ? l[0...[ col - 1, 0 ].max].to_s : l).strip }
      left = left.drop_while { |l| l.blank? || l.match?(/C[óo]digo|SKU:|\A\d{8,14}/) }
      left.take_while { |l| l.present? && !l.match?(/\APRODUTO\b/) }.join(" ").squish.truncate(120).presence ||
        left.reject(&:blank?).first(2).join(" ").squish.truncate(120)
    end

    # anúncio da conta para cada produto: pelo inventory_id (anúncio ou variação), depois pelo SKU; entre anúncios do
    # mesmo estoque, o ativo no Full mais vendido
    def match(lines)
      invs = lines.map { |l| l[:inventory_id] }.compact.uniq
      by_inv = Hash.new { |h, k| h[k] = [] }
      @account.ml_items.where.not(status: "closed")
              .where("ml_items.inventory_refs @> ANY (ARRAY[?]::jsonb[])", invs.map { |i| [ { inventory_id: i } ].to_json })
              .each { |it| Array(it.inventory_refs).each { |r| by_inv[r["inventory_id"]] << it if invs.include?(r["inventory_id"]) } }
      skus = lines.map { |l| l[:sku] }.compact.uniq
      by_sku = @account.ml_items.where.not(status: "closed").where(sku: skus).group_by(&:sku)
      lines.map do |l|
        it = best(by_inv[l[:inventory_id]]) || best(by_sku[l[:sku]])
        l.merge(item_id: it&.item_id, item_title: it&.title, thumbnail: it&.thumbnail)
      end
    end

    def best(items)
      Array(items).uniq(&:item_id).max_by { |i| [ i.status == "active" ? 1 : 0, i.logistic_type == "fulfillment" ? 1 : 0, i.sold_quantity.to_i ] }
    end
  end
end
