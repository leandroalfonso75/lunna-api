# Limites de promoção de um anúncio: por margem (mínima/máxima, %) ou por valor (preço mínimo/máximo, R$) — um ou
# outro (limit_mode). Com "aplicar ao SKU", os outros anúncios do mesmo SKU recebem os mesmos valores; com "aplicar às
# variações", também os anúncios das outras variações do produto (mesmo produto pai no Olist).
module Painel
  module PromotionSettings
    MODES = %w[margin price].freeze
    # Onde os limites valem (22/12/2026, pedido do dono): escolhido na hora de salvar. item = só este anúncio; sku = todos
    # os anúncios do mesmo SKU; variations = o SKU e as outras variações do produto (outros SKUs do mesmo pai no Olist).
    SCOPES = %w[item sku variations].freeze
    FIELDS = %i[min_margin_pct max_margin_pct min_price max_price automation_enabled rules_note].freeze
    TEMP_FIELDS = %i[temp_limit_mode temp_min_margin_pct temp_max_margin_pct temp_min_price temp_max_price temp_until].freeze

    module_function

    # => [ settings gravadas ] ou levanta ActiveRecord::RecordInvalid
    def update(account, item_id, attrs, user)
      item = account.ml_items.find(item_id)
      bool = ActiveModel::Type::Boolean.new
      # "Limites do produto valem para as variações e o SKU" (Configurações › Promoções, ligado por padrão): sem marcar nada,
      # vale para todos; only_this: true grava só neste anúncio (exceção)
      scope = attrs[:scope].to_s
      if SCOPES.include?(scope)
        apply_sku = scope != "item" && item.sku.present?
        apply_variations = scope == "variations"
      else # sem a escolha (chamadas antigas): como antes
        follow = account.company.promo_limits_follow_product && !bool.cast(attrs[:only_this])
        apply_sku = (follow || bool.cast(attrs[:apply_to_sku])) && item.sku.present?
        apply_variations = follow || bool.cast(attrs[:apply_to_variations]) || false
      end
      values = FIELDS.each_with_object({}) { |f, h| h[f] = blank_to_nil(attrs[f]) if attrs.key?(f) }
      values[:automation_enabled] = true if values.key?(:automation_enabled) && values[:automation_enabled].nil?
      values[:rules_note] = values[:rules_note].to_s.strip.first(2000).presence if values.key?(:rules_note)
      values.merge!(temp_values(attrs)) if TEMP_FIELDS.any? { |f| attrs.key?(f) } || attrs.key?(:clear_temp)
      mode = MODES.include?(attrs[:limit_mode].to_s) ? attrs[:limit_mode].to_s : "margin"
      # um desabilita o outro: no modo valor a margem do anúncio é apagada, e vice-versa
      values.merge!(mode == "price" ? { min_margin_pct: nil, max_margin_pct: nil } : { min_price: nil, max_price: nil })

      targets = [ item.item_id ]
      targets += account.ml_items.where(sku: item.sku).where.not(item_id: item.item_id).pluck(:item_id) if apply_sku
      targets += variation_item_ids(account, item) if apply_variations

      skus = account.ml_items.where(item_id: targets).pluck(:item_id, :sku).to_h # o SKU de cada anúncio, não o do que foi salvo
      MlPromotionSetting.transaction do
        targets.uniq.map do |id|
          setting = account.ml_promotion_settings.find_or_initialize_by(item_id: id)
          setting.assign_attributes(values.merge(sku: skus[id] || item.sku, limit_mode: mode, apply_to_sku: apply_sku || false,
                                                 apply_to_variations: apply_variations, updated_by: user))
          setting.save!
          setting
        end
      end
    end

    # Limite temporário: modo (margem/valor), valores e a data até quando vale. clear_temp (ou sem data) apaga.
    def temp_values(attrs)
      bool = ActiveModel::Type::Boolean.new
      empty = TEMP_FIELDS.index_with(nil)
      return empty if bool.cast(attrs[:clear_temp]) || attrs[:temp_until].blank?

      mode = MODES.include?(attrs[:temp_limit_mode].to_s) ? attrs[:temp_limit_mode].to_s : "margin"
      v = empty.merge(temp_limit_mode: mode, temp_until: Date.parse(attrs[:temp_until].to_s))
      if mode == "price"
        v.merge(temp_min_price: blank_to_nil(attrs[:temp_min_price]), temp_max_price: blank_to_nil(attrs[:temp_max_price]))
      else
        v.merge(temp_min_margin_pct: blank_to_nil(attrs[:temp_min_margin_pct]), temp_max_margin_pct: blank_to_nil(attrs[:temp_max_margin_pct]))
      end
    rescue Date::Error
      raise ActiveRecord::RecordInvalid.new(MlPromotionSetting.new.tap { |s| s.errors.add(:base, "Data do limite temporário inválida.") })
    end

    # "Não automatizar promoções neste anúncio" (automation_enabled = false): só muda esse campo, no anúncio e, se
    # pedido, nos outros anúncios do SKU e das variações do produto; os limites de cada um ficam como estão.
    def set_automation(account, item_id, enabled, user, sku: false, variations: false)
      item = account.ml_items.find(item_id)
      targets = [ item.item_id ]
      targets += account.ml_items.where(sku: item.sku).where.not(item_id: item.item_id).pluck(:item_id) if sku && item.sku.present?
      targets += variation_item_ids(account, item) if variations

      MlPromotionSetting.transaction do
        targets.uniq.each do |id|
          setting = account.ml_promotion_settings.find_or_initialize_by(item_id: id)
          setting.sku ||= account.ml_items.where(item_id: id).pick(:sku)
          setting.update!(automation_enabled: enabled, updated_by: user)
        end
      end
      targets.uniq
    end

    # "Ciente, nada a ser feito" em "Para revisar" (pedido do usuário em 18/11/2026): tira o anúncio da guia e da contagem
    # (dismissed: false desfaz). A marca some sozinha quando o anúncio sai de "Para revisar" (PromotionsQuery).
    # promo: a promoção em que o anúncio está agora (PromotionsQuery.promo_key); a marca vale só enquanto ela durar.
    def set_review_dismissed(account, item_id, dismissed, user, promo: nil)
      item = account.ml_items.find(item_id)
      setting = account.ml_promotion_settings.find_or_initialize_by(item_id: item.item_id)
      setting.sku ||= item.sku
      setting.update!(review_dismissed_at: dismissed ? Time.current : nil, review_dismissed_by: dismissed ? user : nil,
                      review_dismissed_promo: dismissed ? promo : nil)
      # "Ciente" é decisão manual: renova a referência da redução de margem (vale a margem de hoje)
      PromotionDropRef.renew!(account, item.item_id, source: "manual", user: user, note: "ciente, nada a ser feito") if dismissed
      setting
    end

    # Anúncios (ativos ou pausados) das outras variações do mesmo produto: SKUs com o mesmo produto pai no Olist.
    # O anúncio equivalente em cada outra variação do produto (a mesma "versão" do anúncio em outra cor/tamanho): entre os
    # anúncios do SKU irmão, o de título mais parecido com o deste (os títulos seguem o mesmo modelo, só muda a variação).
    def counterpart_item_ids(account, item)
      ids = variation_item_ids(account, item)
      return [] if ids.empty?

      mine = title_tokens(item.title)
      account.ml_items.where(item_id: ids, status: "active").pluck(:item_id, :sku, :title).group_by { |_, sku, _| sku }
        .filter_map do |_, rows|
          rows.max_by { |_, _, title| t = title_tokens(title); (mine & t).size.to_f / [ (mine | t).size, 1 ].max }&.first
        end
    end

    def title_tokens(title) = title.to_s.downcase.scan(/[[:alnum:]]+/)

    def variation_item_ids(account, item)
      return [] if item.sku.blank?

      company = account.settings_company
      parent = OlistProduct.where(company_id: company.id, sku: item.sku).where.not(parent_olist_id: nil).pick(:parent_olist_id)
      return [] if parent.nil?

      skus = OlistProduct.where(company_id: company.id, parent_olist_id: parent).where.not(sku: [ nil, "", item.sku ]).pluck(:sku)
      account.ml_items.where(sku: skus, status: %w[active paused]).pluck(:item_id)
    end

    def blank_to_nil(value) = value.to_s.strip.empty? ? nil : value
  end
end
