# Rotina das 03:00 da seção Promoções. Relê a Central de Promoções, calcula a melhor oferta de cada anúncio ativo com
# todas as regras (margem/valor, preço cheio, trava de lucro, aumento de preço) e, conforme o modo da empresa:
#   - simulation: só registra o que faria (nada muda no Mercado Livre);
#   - apply: aplica no ML pela mesma regra da tela (Painel::PromotionActions), um anúncio de cada vez.
# Cada anúncio vira uma linha em ml_promotion_actions ligada à execução (run_id), com o antes e o depois.
#
# A rotina só verifica duas coisas (a escolha e os ajustes finos ficam para a tela e o lote):
#   - o anúncio ficou sem promoção (acabou ou caiu): entra na melhor oferta que já começou (campanha do ML ou, se
#     nenhuma couber, o desconto próprio sem nome);
#   - surgiu uma campanha do ML mais atraente que a atual (pelas regras): troca, ou, se ela começa depois, entra nela
#     e mantém a atual até lá.
#   Não ajusta o preço da promoção atual, não troca por desconto próprio nem por campanha do vendedor e não mexe em
#   anúncio que já tem promoção programada (pending).
# Além disso:
#   - para revisar com OFERTA CABÍVEL (cabe nos limites; pedido do usuário em 03/11/2026): aplica sozinha, sem esperar
#     confirmação. Se ela só fere a regra de aumento (aumentaria o preço com a promoção atual valendo), fica PROGRAMADA
#     para quando a atual acabar (Ml::PromotionsApplyJob no fim dela); se feriria a trava de lucro, não aplica;
#   - para revisar sem cabível: não mexe e registra a regra que barrou;
#   - na melhor, sem custo: não mexe;
#   - anúncio com regra própria em texto, ou com a automação desligada: não mexe e registra o motivo (o texto é para
#     quem opera ler; a rotina não interpreta regras escritas).
module Painel
  class PromotionRoutine
    # baixar_alvo (27/11/2026): a mesma troca de antes, agora com nome próprio quando reduz o lucro dentro da tolerância
    # (que passou a ser medida contra a referência fixa do anúncio, Painel::PromotionDropRef)
    ACT_ON = %w[trocar baixar_alvo sem_promocao acima_maxima abaixo_minima].freeze

    def self.call(account, mode:, trigger: "agendada", user: nil)
      new(account, mode, trigger, user).call
    end

    # Verificação de hora em hora (29/11/2026, opção (b) escolhida pelo usuário): só o anúncio que ficou SEM PROMOÇÃO
    # (a campanha acabou ou o ML encerrou, a relâmpago terminou...) entra já na melhor oferta que caiba nas regras, pela
    # mesma decisão da rotina diária (margem, "não automatizar", catálogo, regra própria, prejuízo, sem custo, trava da
    # escada, preço não crível). Não troca nem tira promoção existente: isso continua só na rotina diária.
    # Usa as promoções que a sincronização já lê a cada hora (nada a mais no ML só para ver); se estão velhas, não age.
    # Só grava a execução (e no relatório) quando aplica ou tenta aplicar; o resto não deixa registro a cada hora.
    LOST_RECENT_ACTION = 2.hours # anúncio mexido há pouco (inclusive retentativa "No candidates" em curso): espera
    LOST_FRESH_DATA = 90.minutes
    LOST_ACTED = %w[aplicado erro].freeze

    def self.lost_check(account)
      new(account, "apply", "sem_promocao_hora", nil).lost_check
    end

    def lost_check
      return nil if Ml::Client.promo_writes_blocked? # sem escrita neste ambiente: a checagem de hora em hora só aplicaria
      MlPromotionRun.close_stale!(@account)
      return nil unless @account.promotions_synced_at.present? && @account.promotions_synced_at > LOST_FRESH_DATA.ago

      actions = @account.ml_promotion_actions.where.not(source: "simulacao")
      recent = actions.where(created_at: LOST_RECENT_ACTION.ago..).distinct.pluck(:item_id)
      # catálogo que a conferência de 1 h tirou da promoção (não ganhou a disputa): não volta a cada hora, só na diária
      recent |= actions.where(source: "catalogo", kind: "sair", created_at: 24.hours.ago..).distinct.pluck(:item_id)
      lost = PromotionsQuery.evaluate_all(@account).select do |ev|
        # prejuízo (limite por valor abaixo do custo): fora da verificação de hora em hora; fica para a rotina diária
        !ev[:error] && ev[:current].nil? && !recent.include?(ev[:item].item_id) && (ev[:best].nil? || ev[:best][:profit].to_f >= 0)
      end
      return nil if lost.empty?

      run = @account.ml_promotion_runs.create!(mode: "apply", trigger: @trigger, started_at: Time.current)
      totals = Hash.new(0)
      lost.each do |ev|
        before = run.actions.where(item_id: ev[:item].item_id).pluck(:id)
        outcome = handle(run, ev)
        if LOST_ACTED.include?(outcome)
          totals[outcome] += 1
        else
          run.actions.where(item_id: ev[:item].item_id).where.not(id: before).delete_all # não age: sem registro de hora em hora
        end
      rescue StandardError => e
        Rails.logger.error("PromotionRoutine.lost_check #{ev[:item].item_id}: #{e.class}: #{e.message}")
        totals["erro"] += 1
      end
      return run.destroy && nil if totals.empty?

      run.update!(status: "done", finished_at: Time.current, totals: totals.merge("anuncios" => totals.values.sum))
      run
    end

    def initialize(account, mode, trigger, user)
      @account = account
      # sem escrita de promoções neste ambiente (Ml::Client.promo_writes_blocked?): toda rodada é simulação
      @mode = Ml::Client.promo_writes_blocked? ? "simulation" : mode
      @trigger = trigger
      @user = user
    end

    # sync: false = usa as ofertas já lidas (comparação "hoje × proposta", PromotionEngineCompare).
    def call(sync: true)
      MlPromotionRun.close_stale!(@account)
      run = @account.ml_promotion_runs.create!(mode: @mode, trigger: @trigger, user: @user, started_at: Time.current)
      if sync
        Ml::OAuth.refresh!(@account)
        client = Ml::Client.new(access_token: @account.access_token)
        Ml::Sync::Promotions.call(client, @account)
        Ml::Sync::CatalogStatus.call(client, @account)
      end

      totals = Hash.new(0)
      PromotionsQuery.evaluate_all(@account).each do |ev|
        outcome = ev[:error] ? failed_item(run, ev) : handle(run, ev)
        totals["renovacao"] += 1 if outcome == "sem_mudanca" && renew_own_discount(run, ev)
        totals[outcome] += 1
      end
      run.update!(status: "done", finished_at: Time.current, totals: totals.merge("anuncios" => totals.values.sum))
      run
    rescue Ml::OAuth::Error => e
      run&.update!(status: "failed", finished_at: Time.current, error: "Conta do Mercado Livre precisa ser autorizada de novo: #{e.message}".truncate(500))
      run
    rescue StandardError => e
      run&.update!(status: "failed", finished_at: Time.current, error: e.message.truncate(500))
      raise
    end

    private

    # Anúncio que não deu para avaliar: registra no relatório e segue com os demais.
    def failed_item(run, ev)
      @account.ml_promotion_actions.create!(run: run, item_id: ev[:item].item_id, kind: "pular", ok: false,
                                            source: @mode == "apply" ? "rotina" : "simulacao", error: "não avaliado: #{ev[:error]}")
      "erro"
    rescue StandardError
      "erro"
    end

    # => chave do total: aplicado | simulado | erro | revisar | regra_propria | automacao_desligada | sem_mudanca
    def handle(run, ev)
      row = ev[:row]
      status = row[:status][:key]
      setting = ev[:setting]

      if setting && !setting.automation_enabled
        # "não automatizar": não mexe, mas registra a melhor oferta como sugestão
        return skip(run, ev, "automacao_desligada", "marcado para não automatizar promoções (só muda pela tela)", to: ev[:best].present? && !ev[:best][:as_is])
      end
      if ev[:item].catalog_listing && !@account.company.promo_include_catalog
        return skip(run, ev, "catalogo_fora", "anúncio de catálogo fora da automação (Promoções > Incluir anúncios de catálogo)",
                    to: ev[:best].present? && !ev[:best][:as_is])
      end
      if ev[:item].catalog_listing && row.dig(:catalog_info, :state) == "perdendo"
        return catalog_losing(run, ev, row[:catalog_info])
      end
      if ev[:current] && (ev[:evaluated] || []).any? { |e| e[:as_is] && e[:offer].status == "pending" }
        return skip(run, ev, "sem_mudanca", "já tem promoção programada para começar depois; a atual segue até lá")
      end
      if %w[para_revisar programado].include?(status) # programado: a troca já marcada é conferida de novo em fitting
        fit = fitting_for(ev)
        return fitting(run, ev, fit) if fit && !text_rule?(ev)
        if fit.nil? && ev[:evaluator]&.nova? && ev[:evaluator].full_price_fits?
          return skip(run, ev, "sem_mudanca", full_price_note(ev))
        end
        if fit.nil? && ev[:evaluator]&.nova? && (why = ev[:evaluator].full_price_reason)
          return skip(run, ev, "revisar", "nenhum preço cabe nos limites deste produto: as ofertas ficam "                       "#{row.dig(:review, :label) || 'fora'} e o preço cheio fica #{why}; ajuste os limites", kind: "revisar")
        end

        return skip(run, ev, "revisar", row.dig(:review, :label) || "nenhuma oferta cabe nas regras", kind: "revisar")
      end
      return unreachable(run, ev, setting) if status == "minima_inalcancavel"
      return skip(run, ev, "sem_mudanca", full_price_note(ev)) if status == "preco_cheio"
      return "sem_mudanca" unless ACT_ON.include?(status) && ev[:best] && !ev[:best][:as_is]
      return skip(run, ev, "regra_propria", "regra própria do anúncio: #{setting.rules_note.truncate(120)}") if text_rule?(ev)

      target, why = routine_target(ev)
      return skip(run, ev, "sem_mudanca", why) unless target

      ev = ev.merge(best: target)
      if (block = credibility_block(ev))
        return locked(run, ev, block)
      end
      return simulate(run, ev) unless @mode == "apply"

      outcome = apply(run, ev)
      return outcome unless outcome == "erro" && refused_credibility?(run, ev)

      locked(run, ev, "o Mercado Livre recusou #{ev[:best][:offer].name.presence || 'a oferta'} (preço não crível)")
    end

    # Recusa "discounted price is not credible" (ERROR_CREDIBILITY_DISCOUNTED_PRICE, conferido em 08/11/2026): o ML não
    # aceita desconto com preço acima do menor preço que o anúncio praticou nos últimos 30 dias (regra do preço de
    # referência). Depois de uma recusa assim, a rotina não insiste todo dia: manda para revisar com o preço que o ML
    # aceitaria e a data em que a trava sai, enquanto o preço proposto ficar acima desse menor preço.
    CREDIBILITY = "CREDIBILITY_DISCOUNTED_PRICE"
    CREDIBILITY_DAYS = 30
    # A trava só vale para desconto do próprio vendedor (desconto próprio, relâmpago, campanha do vendedor). Campanha do
    # ML (ex.: 12.12) informa a faixa de preço que aceita (min/max_discounted_price), que o avaliador já confere
    # (02/12/2026: a trava segurava a 12.12 a R$ 39,04 num anúncio em que o ML aceitava até R$ 47,21).
    SELLER_DISCOUNT_TYPES = %w[PRICE_DISCOUNT LIGHTNING SMART_LIGHTNING SELLER_CAMPAIGN].freeze

    def credibility_block(ev)
      return nil unless SELLER_DISCOUNT_TYPES.include?(offer_of(ev[:best])&.promotion_type)

      item_id = ev[:item].item_id
      refused = @account.ml_promotion_actions.where(item_id: item_id, ok: false).where("created_at > ?", 14.days.ago)
                        .where("error ILIKE ?", "%#{CREDIBILITY}%").exists?
      return nil unless refused

      price = ev[:best][:price].to_f
      sales = MlOrderItem.joins("JOIN ml_orders o ON o.order_id = ml_order_items.order_id")
                         .where(o: { ml_account_id: @account.id }).where(item_id: item_id)
                         .where("o.date_created > ?", CREDIBILITY_DAYS.days.ago).where.not(o: { status: %w[cancelled invalid] })
                         .pluck("ml_order_items.unit_price", "o.date_created")
      # o preço que o anúncio mostrou nas promoções (registrado a cada rodada como "antes") também conta, mesmo sem venda
      shown = @account.ml_promotion_actions.where(item_id: item_id).where("created_at > ?", CREDIBILITY_DAYS.days.ago)
                      .where.not(from_price: nil).pluck(:from_price, :created_at)
      all = sales + shown
      low = all.map { |p, _| p.to_f }.min
      # a trava conta da última vez em que o anúncio esteve nesse menor preço
      at = all.select { |p, _| low && p.to_f <= low + 0.005 }.map(&:last).max
      return nil if low.nil? || price <= low.to_f + 0.005

      free_on = (at + CREDIBILITY_DAYS.days).to_date
      "o Mercado Livre recusou o desconto (preço não crível): ele só aceita promoção abaixo do menor preço praticado nos " \
        "últimos 30 dias (#{brl(low)} em #{at.to_date.strftime('%d/%m')}). Proposto: #{brl(price)}. A trava sai em " \
        "#{free_on.strftime('%d/%m')}; até lá, só com preço até #{brl(low)} (confira a margem)."
    end

    def brl(v) = "R$ #{format('%.2f', v.to_f).tr('.', ',')}"

    # Oferta preferida travada (ou recusada) pelo preço não crível: passa para a próxima que cabe nas regras e não é
    # desconto do vendedor — campanha do ML, inclusive a que começa nos próximos dias (fica programada no ML).
    # Só vai para "revisar" quando nada cabe. O motivo fica no histórico do anúncio.
    def locked(run, ev, block)
      alt = alternative(ev)
      return skip(run, ev, "revisar", block, kind: "revisar", to: true) unless alt

      ev = ev.merge(best: alt)
      return simulate(run, ev) unless @mode == "apply"

      outcome = apply(run, ev, force: true)
      if outcome == "aplicado"
        start = alt[:offer].start_date
        when_txt = start.present? && start > Time.current ? "programada para começar em #{start.in_time_zone('America/Sao_Paulo').strftime('%d/%m')}" : "aplicada"
        note = "#{offer_of(alt).name.presence || 'campanha do Mercado Livre'} #{when_txt} por #{brl(alt[:price])} " \
               "(margem #{format('%.1f', alt[:margin_pct].to_f).tr('.', ',')}%), no lugar da oferta travada: #{block.truncate(220)}"
        run.actions.where(item_id: ev[:item].item_id).order(:id).last&.update_columns(error: note.truncate(500))
      end
      outcome
    end

    # a melhor oferta que cabe nas regras entre as campanhas do ML (as que já começaram primeiro, depois as próximas)
    def alternative(ev)
      return nil unless ev[:evaluator]

      cands = (ev[:evaluated] || []).select do |e|
        e[:valid] && !e[:as_is] && e[:offer].status != "pending" && !SELLER_DISCOUNT_TYPES.include?(e[:offer].promotion_type) &&
          !(ev[:current] && e[:offer].promotion_id == ev[:current][:offer].promotion_id && e[:offer].promotion_type == ev[:current][:offer].promotion_type)
      end
      return nil if cands.empty?

      started = cands.reject { |e| e[:offer].start_date.present? && e[:offer].start_date > Time.current }
      ev[:evaluator].best(started.presence || cands)
    end

    def refused_credibility?(run, ev)
      run.actions.where(item_id: ev[:item].item_id, ok: false).where("error ILIKE ?", "%#{CREDIBILITY}%").exists?
    end

    # Catálogo (com "Incluir anúncios de catálogo na automatização"): perdendo a vitrine, aplica a oferta que chega ao
    # preço para ganhar, se ela couber nas regras; depois, a conferência de 1 em 1 hora (CatalogCheck).
    def catalog_losing(run, ev, info)
      entry = ev[:catalog_entry]
      unless entry&.dig(:valid)
        return skip(run, ev, "sem_mudanca", "catálogo perdendo (ganha a #{format('%.2f', info[:price_to_win].to_f).tr('.', ',')}): #{info[:message]}")
      end

      ev = ev.merge(best: entry)
      @mode == "apply" ? apply(run, ev, price: entry[:offer].flexible? ? entry[:price] : nil) : simulate(run, ev)
    end

    # Oferta cabível do anúncio (cabe nos limites), quando muda algo em relação a hoje.
    def fitting_for(ev)
      return nil unless ev[:evaluator]

      fit = ev[:evaluator].fitting((ev[:evaluated] || []).map { |e| e[:offer] }.uniq)
      return nil unless fit

      cur = ev[:current]
      same = cur && cur[:offer].promotion_id == fit[:offer].promotion_id && cur[:offer].promotion_type == fit[:offer].promotion_type &&
             (cur[:price].to_f - fit[:price].to_f).abs < 0.005
      same ? nil : fit
    end

    # Renovar o desconto próprio (Configurações › Promoções, regra nova): se o desconto próprio em que o anúncio está vence
    # antes da próxima rodada, programa a escolha da melhor oferta para 5 minutos depois do fim (se nada do ML couber,
    # entra de novo no desconto próprio, por mais 30 dias). => true se programou (ou programaria, na simulação).
    RENEW_WINDOW = 26.hours
    RENEW_NOTE = "renovação do desconto próprio".freeze

    def renew_own_discount(run, ev)
      return false unless ev[:evaluator]&.nova? && @account.company.promo_renew_own_discount
      return false if ev[:setting] && !ev[:setting].automation_enabled
      return false if ev[:item].catalog_listing && !@account.company.promo_include_catalog

      cur = ev[:current]
      return false unless cur && cur[:offer].promotion_type == "PRICE_DISCOUNT"

      finish = cur[:offer].finish_date
      return false unless finish && finish > Time.current && finish <= Time.current + RENEW_WINDOW
      return false if @account.ml_promotion_actions.pending_schedules.where(item_id: ev[:item].item_id).where.not(source: "simulacao")
                              .where("error ILIKE ?", "%#{RENEW_NOTE}%").exists?

      at = finish + 5.minutes
      Ml::PromotionsApplyJob.set(wait_until: at).perform_later(@account.id, [ ev[:item].item_id ], nil, nil) if @mode == "apply"
      when_text = finish.in_time_zone("America/Sao_Paulo").strftime("%d/%m %H:%M")
      record(run, ev, "agendar", ok: true, to: false, effective_at: at,
             error: "#{RENEW_NOTE} #{@mode == 'apply' ? 'programada' : 'seria programada'}: ele vence em #{when_text} e a melhor oferta é escolhida de novo")
      true
    end

    INCREASE_PREFIX = "aumentaria o preço".freeze

    # Regra em texto livre do anúncio (`ml_promotion_settings.rules_note`): a regra anterior pula o anúncio (a rotina não
    # lê texto). Na regra simples o campo saiu da tela e não vale mais (09/12/2026): o "Limite com data" faz esse papel.
    def text_rule?(ev)
      ev[:setting]&.rules_note.present? && !ev[:evaluator]&.nova?
    end

    # Regra nova: nenhuma oferta cabe e o preço cheio cabe nos limites. Não há o que fazer agora (só troca antes do fim se
    # baixar o preço): sem promoção já está certo; com a atual, volta ao preço cheio quando ela acabar.
    def full_price_note(ev)
      cur = ev[:current]
      return "nenhuma oferta cabe nos limites; o preço cheio cabe: fica sem promoção" unless cur

      finish = cur[:offer].finish_date
      when_txt = finish ? " em #{finish.in_time_zone('America/Sao_Paulo').strftime('%d/%m')}" : ""
      "nenhuma oferta cabe nos limites; quando #{cur[:offer].name.presence || cur[:label]} acabar#{when_txt}, o anúncio fica no preço cheio, que cabe"
    end

    # Mínima inalcançável (pedido do usuário em 15/11/2026): nem o preço cheio atinge a margem mínima. Fica na oferta mais
    # perto da mínima (a de maior margem); se ela só subiria o preço com a promoção atual valendo, programa para o fim da
    # atual. Prejuízo em qualquer oferta (margem <= 0): fica como está.
    def unreachable(run, ev, setting)
      return skip(run, ev, "regra_propria", "regra própria do anúncio: #{setting.rules_note.truncate(120)}") if text_rule?(ev)

      closest = ev[:evaluator]&.closest_to_min((ev[:evaluated] || []).map { |e| e[:offer] })
      return skip(run, ev, "inalcancavel", "mínima inalcançável e nenhuma oferta disponível") if closest.nil?

      margin = ev[:evaluator].rule_margin(closest).to_f
      if margin <= 0
        return skip(run, ev, "inalcancavel", format("mínima inalcançável e prejuízo em qualquer oferta (melhor: %.1f%%): fica como está", margin).tr(".", ","))
      end
      cur = ev[:current]
      if cur && cur[:margin_pct] && ev[:evaluator].rule_margin(cur).to_f >= margin - 0.005
        return skip(run, ev, "inalcancavel", "mínima inalcançável: já está na oferta mais perto da mínima")
      end

      ev = ev.merge(best: closest)
      if (block = credibility_block(ev))
        return locked(run, ev, block)
      end
      return fitting(run, ev, closest) if closest[:soft_reason].present?

      @mode == "apply" ? apply(run, ev, price: closest[:offer].flexible? ? closest[:price] : nil, force: true) : simulate(run, ev)
    end

    # Aplica a cabível: na hora (sem regra ferida) ou programada para o fim da promoção atual (só a regra de aumento
    # ferida). A trava de lucro não é furada pela rotina.
    def fitting(run, ev, fit)
      soft = fit[:soft_reason].to_s
      ev = ev.merge(best: fit)
      if (block = credibility_block(ev))
        return locked(run, ev, block)
      end
      if soft.blank?
        return @mode == "apply" ? apply(run, ev, force: true) : simulate(run, ev)
      end
      unless soft.start_with?(INCREASE_PREFIX) && ev[:current]
        return skip(run, ev, "revisar", "oferta cabível não aplicada: #{soft}", kind: "revisar")
      end

      finish = ev[:current][:offer].finish_date || PromotionActions.period_of(@account, ev[:current][:offer]).last
      return skip(run, ev, "revisar", "oferta cabível aumentaria o preço e a promoção atual não tem data de fim", kind: "revisar") unless finish

      # só conta agendamento de verdade: o registro de uma simulação não cria a tarefa (até 04/11/2026 contava e a rotina
      # pulava o anúncio achando que já estava programado)
      if @account.ml_promotion_actions.pending_schedules.where(item_id: ev[:item].item_id, to_type: fit[:offer].promotion_type,
                                                               to_promotion_id: fit[:offer].promotion_id).where.not(source: "simulacao").exists?
        return skip(run, ev, "sem_mudanca", "oferta cabível já programada para quando a promoção atual acabar")
      end

      at = finish + 5.minutes
      when_text = finish.in_time_zone("America/Sao_Paulo").strftime("%d/%m %H:%M")
      if @mode == "apply"
        target = { "promotion_id" => fit[:offer].promotion_id.to_s, "promotion_type" => fit[:offer].promotion_type, "force" => true }
        Ml::PromotionsApplyJob.set(wait_until: at).perform_later(@account.id, [ ev[:item].item_id ], nil, target)
      end
      record(run, ev, "agendar", ok: true, effective_at: at,
             error: "#{@mode == 'apply' ? 'programada' : 'seria programada'} para quando a promoção atual acabar (#{when_text}): #{soft}")
      @mode == "apply" ? "aplicado" : "simulado"
    end

    # O que a rotina pode aplicar: => [oferta, nil] ou [nil, motivo de não mexer].
    def routine_target(ev)
      current, best, evaluated = ev[:current], ev[:best], ev[:evaluated] || []
      if current.nil?
        # sem promoção: só oferta que já começou (a programada, se houver, assume quando começar)
        now = evaluated.reject { |e| e[:offer].start_date.present? && e[:offer].start_date > Time.current }
        pick = ev[:evaluator] ? ev[:evaluator].best(now) : best
        return pick ? [ pick, nil ] : [ nil, "sem promoção e nenhuma oferta que comece já cabe nas regras" ]
      end
      type = best[:offer].promotion_type
      # regra nova: o avaliador só deixa passar o que baixa o preço; ajustar a atual ou ir para o desconto próprio
      # (quando nenhuma campanha do ML cabe) também vale na rotina
      return [ best, nil ] if ev[:evaluator]&.nova?

      if best[:offer].promotion_id == current[:offer].promotion_id && type == current[:offer].promotion_type
        return [ nil, "a rotina não ajusta o preço da promoção atual" ]
      end
      if %w[PRICE_DISCOUNT SELLER_CAMPAIGN].include?(type)
        return [ nil, "a rotina só troca por campanha do ML (desconto próprio só quando o anúncio fica sem promoção)" ]
      end

      [ best, nil ]
    end

    def simulate(run, ev)
      kind = PromotionActions.kind_for(@account, ev[:current], ev[:best])
      record(run, ev, kind, ok: true)
      "simulado"
    end

    def apply(run, ev, price: nil, force: false)
      o = ev[:best][:offer]
      target = { promotion_id: o.promotion_id.to_s, promotion_type: o.promotion_type, action: o.active? ? "editar_preco" : "aderir" }
      target[:price] = price if price
      target[:force] = true if force
      result = PromotionActions.apply(@account, ev[:item].item_id, source: "rotina", run: run, target: target)
      CatalogCheck.schedule(@account, ev[:item], result.action) if result.ok && ev[:item].catalog_listing && result.action
      result.ok ? "aplicado" : "erro"
    rescue Ml::Client::Error, ActiveRecord::RecordNotFound => e
      record(run, ev, "trocar", ok: false, error: e.message)
      "erro"
    end

    def skip(run, ev, key, reason, kind: "pular", to: false)
      record(run, ev, kind, ok: true, error: reason, to: to)
      key
    end

    def record(run, ev, kind, ok:, error: nil, to: true, effective_at: nil)
      from = ev[:current]
      best = to ? ev[:best] : ev[:row].dig(:review, :blocked_best)
      effective_at ||= kind == "agendar" && best&.dig(:offer) ? PromotionActions.start_of(@account, best[:offer]) : nil
      periods = PromotionActions.period_columns(@account, from, best&.dig(:offer) ? best : nil)
      @account.ml_promotion_actions.create!(
        **periods, effective_at: effective_at,
        run: run, item_id: ev[:item].item_id, kind: kind, source: @mode == "apply" ? "rotina" : "simulacao", user: @user,
        ok: ok, error: error&.truncate(500),
        from_promotion_id: from&.dig(:offer)&.promotion_id, from_type: from&.dig(:offer)&.promotion_type,
        from_name: from && (from[:offer].name.presence || from[:label]), from_price: from&.dig(:price),
        from_margin_pct: from&.dig(:margin_pct), from_profit: from&.dig(:profit),
        to_promotion_id: offer_of(best)&.promotion_id, to_type: offer_of(best)&.promotion_type,
        to_name: best && (offer_of(best)&.name.presence || best[:label] || best[:name]), to_price: best&.dig(:price),
        to_margin_pct: best&.dig(:margin_pct), to_profit: best&.dig(:profit),
        gain: to && from && best ? (best[:profit] - from[:profit]).round(2) : nil
      )
    end

    # A melhor oferta vem como avaliação (com :offer) e a barrada da revisão vem já resumida (sem :offer).
    def offer_of(entry)
      return nil if entry.nil?

      entry[:offer] || Struct.new(:promotion_id, :promotion_type, :name).new(entry[:promotion_id], entry[:type], entry[:name])
    end
  end
end
