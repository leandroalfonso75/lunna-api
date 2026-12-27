# Envios ao Full a caminho (26/12/2026, pedido do dono): confere a chegada dos envios registrados no Lunna
# (`ml_full_inbounds`) pelas operações de estoque do Full (GET /stock/fulfillment/operations/search, tipo
# INBOUND_RECEPTION). A API pública do ML não lista os envios do vendedor; o "recebido" de cada linha é recalculado do
# zero a cada conferência: os recebimentos de cada inventory_id desde o envio mais antigo em aberto vão para os envios
# na ordem em que foram mandados (o mais antigo primeiro). Envio todo recebido vira "recebido"; com mais de 60 dias,
# "expirado". Somente leitura no ML; a cota dessa API é curta, por isso no máximo MAX_INVENTORIES por rodada e cada
# conta conferida a cada EVERY.
module Ml
  module Sync
    module FullInbounds
      EVERY = 30.minutes
      MAX_INVENTORIES = 40
      MAX_PAGES = 10
      RECEPTION = "INBOUND_RECEPTION".freeze
      Result = Struct.new(:notes, :checked, keyword_init: true)

      def self.call(client, account, now: Time.current, force: false)
        notes = []
        open = account.ml_full_inbounds.a_caminho.order(:sent_at).to_a
        expired, open = open.partition { |i| i.sent_at < now - MlFullInbound::EXPIRES_AFTER }
        expired.each { |i| i.update!(status: "expirado", closed_at: now) }
        return Result.new(notes: notes, checked: 0) if open.empty?
        return Result.new(notes: notes, checked: 0) if !force && open.all? { |i| i.checked_at.present? && i.checked_at > now - EVERY }

        fill_inventory(account, open)
        invs = open.flat_map { |i| i.lines.map { |l| l["inventory_id"] } }.compact_blank.uniq.first(MAX_INVENTORIES)
        receipts = {}
        invs.each do |inv|
          from = open.select { |i| i.lines.any? { |l| l["inventory_id"] == inv } }.map(&:sent_at).min
          receipts[inv] = receptions(client, account, inv, from, now)
        rescue Ml::Client::Error => e
          notes << "envio ao Full #{inv}: #{e.message.to_s.truncate(100)}"
        end

        allocate(open, receipts)
        open.each do |i|
          done = i.lines.all? { |l| l["received"].to_i >= l["quantity"].to_i }
          i.update!(lines: i.lines, checked_at: now, status: done ? "recebido" : "a_caminho", closed_at: done ? now : nil)
        end
        Result.new(notes: notes, checked: receipts.size)
      end

      # [[momento, unidades]] dos recebimentos de envio do inventory_id desde `from`
      def self.receptions(client, account, inv, from, now)
        out = []
        scroll = nil
        MAX_PAGES.times do
          data = client.fulfillment_operations(account.seller_id, inv, date_from: from.in_time_zone("America/Sao_Paulo").to_date, date_to: now.in_time_zone("America/Sao_Paulo").to_date + 1, scroll: scroll)
          rows = Array(data["results"])
          rows.each do |op|
            next unless op["type"] == RECEPTION

            at = Time.zone.parse(op["date_created"].to_s)
            next if at.nil? || at < from

            units = units_of(op["detail"] || {})
            out << [ at, units ] if units.positive?
          end
          scroll = data.dig("paging", "scroll").presence || data["scroll"].presence
          break if rows.empty? || scroll.blank?
        end
        out.uniq.sort_by(&:first)
      end

      # unidades recebidas numa operação: as disponíveis e as que entraram indisponíveis (ex.: em processo interno)
      def self.units_of(detail)
        detail["available_quantity"].to_i + Array(detail["not_available_detail"]).sum { |d| d["quantity"].to_i }
      end

      # recebimentos de cada inventory_id para as linhas dos envios, do envio mais antigo ao mais novo
      def self.allocate(open, receipts)
        open.each { |i| i.lines.each { |l| l["received"] = 0 if receipts.key?(l["inventory_id"]) } }
        receipts.each do |inv, list|
          list.each do |at, units|
            open.each do |i|
              break if units <= 0
              next if i.sent_at > at

              i.lines.each do |l|
                next unless l["inventory_id"] == inv

                take = [ l["quantity"].to_i - l["received"].to_i, units ].min
                next unless take.positive?

                l["received"] = l["received"].to_i + take
                units -= take
              end
            end
          end
        end
      end

      # anúncio que ainda não estava no Full quando o envio foi registrado ganha o inventory_id depois (sincronização)
      def self.fill_inventory(account, open)
        missing = open.flat_map { |i| i.lines.select { |l| l["inventory_id"].blank? }.map { |l| l["item_id"] } }.uniq
        return if missing.empty?

        found = account.ml_items.where(item_id: missing).to_h { |it| [ it.item_id, inventory_for(it) ] }
        open.each do |i|
          i.lines.each { |l| l["inventory_id"] = found[l["item_id"]] if l["inventory_id"].blank? && found[l["item_id"]].present? }
        end
      end

      def self.inventory_for(item)
        refs = Array(item.inventory_refs)
        (refs.find { |r| r["sku"].present? && r["sku"] == item.sku } || refs.first)&.dig("inventory_id")
      end
    end
  end
end
