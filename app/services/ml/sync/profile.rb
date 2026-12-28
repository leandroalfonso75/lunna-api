# Nome da conta (15/12/2026, pedido do dono): o Lunna mostra o apelido (`nickname`) do perfil do vendedor no Mercado
# Livre, o mesmo de perfil.mercadolivre.com.br/<APELIDO>. Quando o vendedor muda o apelido no ML, a próxima rodada de
# sincronização (a cada poucos minutos, e no "Atualizar agora") lê GET /users/me e atualiza a conta. O identificador da
# conta continua sendo o seller_id (o id do usuário no ML), que não muda.
# Desde 28/12/2026 guarda também o tipo de documento do vendedor (CPF ou CNPJ): conta CPF manda a venda com DC-e.
module Ml
  module Sync
    module Profile
      module_function

      # => o apelido novo quando mudou; nil quando não mudou ou o ML não respondeu com ele
      def call(client, account)
        me = client.me
        return nil unless me.is_a?(Hash) && me["id"].to_i == account.seller_id.to_i

        doc_type = me.dig("identification", "type").to_s.upcase.presence
        account.update_columns(doc_type: doc_type) if doc_type && doc_type != account.doc_type
        # Inscrição Estadual no perfil do ML (orienta o "Perfil fiscal" de Configurações > Contas, 28/12/2026)
        ie = me.dig("company", "state_tax_id").to_s.strip
        has_ie = ie.present? && !ie.casecmp?("ISENTO")
        account.update_columns(state_tax_id_present: has_ie) if me.key?("company") && account.state_tax_id_present != has_ie

        nickname = me["nickname"].to_s.strip
        return nil if nickname.blank? || nickname == account.nickname

        old = account.nickname
        account.update!(nickname: nickname)
        Rails.logger.info("[sync] conta #{account.id}: apelido do ML mudou de #{old} para #{nickname}")
        nickname
      end
    end
  end
end
