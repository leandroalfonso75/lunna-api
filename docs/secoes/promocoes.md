# Promoções

Promoções da **Central de Promoções do Mercado Livre** por anúncio: a promoção atual, a melhor oferta disponível
(maior margem dentro da margem mínima e máxima) e o ganho da troca. Proposta completa e fases:
[Seção Promoções do Lunna: proposta](https://claude.ai/artifact/524x29CDnNHJy2wo7rrwEg).

**Regra de escolha:** existe uma só desde 27/12/2026 (ver "Regra de escolha e tela", abaixo). A regra "Anterior" (trava
de lucro, tolerância de redução de margem com referência fixa por anúncio, permissão de aumento do preço e escolha pela
margem %) foi retirada a pedido do usuário; os trechos sobre ela abaixo ficam como histórico. O código pode ser
recuperado pelo git (commit anterior à retirada: `Painel::PromotionEngine`, `PromotionEngineCompare`, `PromotionDropRef`
e os ramos `nova?` do `PromotionEvaluator`).

Fase 1 (pronta): ver, comparar, configurar margens e exportar. Fase 2 (pronta): aplicar a melhor oferta, entrar numa
oferta, ajustar o preço e sair, por anúncio ou em lote, **só administradores e sempre com confirmação na tela**. Fase 3
(pronta): rotina automática agendada por horário e dias, em simulação ou aplicação real (ver "Rotina automática").

## O que a tela mostra
- **Cartões** clicáveis: abrem a guia Anúncios já filtrada (Em promoção = todos; Sem promoção; Trocas; Para revisar).
  "Configurar promoções" (alto da tela) leva a Configurações → Promoções.
- **Cartões:** anúncios em promoção, sem promoção, trocas que rendem mais (com o ganho somado por unidade) e abaixo
  da margem mínima.
- **Aba Anúncios:** as variações de um produto (mesmo produto pai no Olist) ficam agrupadas numa linha do produto, com
  o nome do pai, quantas variações e anúncios, faixa de preço e a situação mais urgente; clicando, abrem os anúncios
  dentro. "Limites do produto" grava os limites em todas as variações e nos anúncios do mesmo SKU. Anúncio sem pai
  fica numa linha própria. As guias de situação mostram a contagem de anúncios entre parênteses. Um anúncio ativo por linha, com preço cheio, promoção atual (preço, margem e lucro por unidade),
  melhor oferta, ganho por unidade e situação: Trocar por melhor, Baixar preço até o alvo, Sem promoção, Abaixo da mínima, Na melhor, Sem custo.
  Filtros por situação, por promoção e busca por anúncio, título ou SKU.
- **Painel do anúncio (clique na linha):** todas as ofertas do anúncio com preço, parte do ML, tarifa e margem (a
  melhor marcada) e o formulário de margem mínima e máxima, com "aplicar aos outros anúncios do SKU".
- **Aba Promoções do ML:** cada promoção da Central com tipo, situação, período, anúncios ativos e candidatos;
  "Ver anúncios" filtra a aba Anúncios por ela.
- **Levar a mesma promoção ao produto:** na confirmação de entrar/trocar, dá para marcar "aplicar aos outros anúncios
  do SKU" e "às variações do produto"; eles vão para a fila (`PromotionActions.extend_to_related`), cada um pelo seu
  preço e seus limites.
- **Aplicar (administrador):** no painel do anúncio, "Aplicar a melhor oferta", "Entrar"/"Ajustar" em cada oferta e
  "Sair da promoção"; cada um mostra antes o que vai acontecer (de onde sai, para onde vai, preço e margem) e só age
  depois de "Confirmar". Na lista, marcar anúncios (ou "Marcar os desta página que podem melhorar") e "Aplicar a melhor
  oferta nos marcados": vai para a fila (`Ml::PromotionsApplyJob`), um anúncio de cada vez.
- **Percorrer a lista:** no painel do anúncio, "Próximo anúncio →" abre o seguinte da lista (na ordem da tela, entrando
  nos produtos com variações) sem mudar nada; na confirmação de aplicar ou sair, "Confirmar e ir para o próximo" aplica
  e, se o ML aceitou, já abre o seguinte. O cabeçalho da tabela fica fixo ao rolar.
- **Aba Histórico:** cada ação (pela tela, em lote ou pela rotina) com de/para, preço, margem, ganho, quem e o
  resultado do ML.
- **Exportar todas (CSV):** uma linha por anúncio e oferta (ativa ou candidata), com preços, faixa, parte do ML,
  margem e lucro. Separador `;` e vírgula decimal, para abrir direto no Excel.

## Regras
- **Margem da oferta** (`Painel::PromotionEvaluator`), sempre **pós Ads** ("margem real" e "lucro real" na tela):
  lucro = preço + parte do ML − custo − tarifa − frete − imposto − despesas operacionais − Ads; margem = lucro ÷ preço.
  - Ads: custo de Ads por unidade do anúncio nos últimos 15 dias fechados = gasto (`ml_ad_item_dailies`) ÷ unidades
    vendidas no mesmo período (vendas não canceladas). Sem gasto, ou gasto sem venda, vale zero (a tela mostra o gasto).
  - O painel do anúncio mostra os custos por unidade linha a linha, hoje e depois da melhor oferta.
  - Parte do ML: ofertas com desconto dividido (`meli_percentage`) — o ML banca esse % do preço original.
  - Tarifa: a do ML no preço da oferta (`/sites/MLB/listing_prices`, guardada em `ml_promotion_offers.fees`); em outro
    preço, % da tarifa × preço + taxa fixa.
  - Frete, custo, imposto e despesas operacionais: os mesmos da seção Anúncios.
- **Preço da oferta:** fixo (SMART, PRICE_MATCHING, relâmpago com ML, DOD) ou, nas de faixa (campanha do vendedor,
  DEAL, desconto próprio, relâmpago), o maior preço permitido. Com margem máxima, desce o preço até ela.
- **O preço cheio do anúncio nunca muda** e é o teto (`price_cap`): a promoção parte dele e o preço final fica abaixo
  dele. O preço final pode subir ou descer em relação ao de hoje (cheio 100, promoção a 90, pode ir a 92), dentro dos
  limites. Motivo: acima de R$ 79 o frete grátis é obrigatório e pago pelo vendedor. As margens mínima e máxima (ou os valores)
  são os limites do preço de venda depois do desconto: oferta abaixo da mínima ou acima da máxima não serve, inclusive a
  atual ("Acima da máxima" pede um desconto maior).
- **Aumento do preço final:** enquanto a promoção atual estiver valendo, nenhuma oferta pode deixar o preço final acima
  do de hoje (oferta fixa acima não serve; nas de faixa, o preço para no de hoje); o que subiria o preço espera a atual
  acabar. A permissão de aumento (`companies.promo_allow_price_increase`) saiu com a regra anterior em 27/12/2026 (a
  coluna fica no banco, sem uso). Os limites antigos de aumento por faixa (2%/3%/5%/7%) e a regra da casa de cem foram
  retirados em 29/10.
- **Base da margem** (`promo_margin_basis`: `after_ads` | `before_ads`): a margem mínima e a máxima valem sobre o lucro
  pós Ads ou sobre o lucro antes do Ads. Os dois lucros são calculados e mostrados (coluna "Lucro antes do Ads").
- **Alvo do preço** (`promo_price_target`: `min` | `max`): o preço final fica mais perto da margem mínima (a máxima é
  barreira) ou da máxima (a mínima é piso).
- **Oferta relâmpago** (`promo_allow_lightning`, "Autorizar a adesão de Oferta Relâmpago"): sem autorização, a relâmpago
  (`LIGHTNING`, `SMART_LIGHTNING`) não é escolhida; com ela, entra como as demais, dentro dos limites de margem.
- **Para revisar:** anúncio em que nenhuma oferta cabe nas regras e a promoção atual também não (ou não há promoção).
  Nada é aplicado; a guia vermelha "Para revisar" lista cada um com a regra que barrou a atual e as que barraram as
  ofertas (`review` na API), a **melhor oferta barrada** (maior margem entre as que não cabem, com o que faltou) e a
  sugestão do que mudar nos limites para ela caber ("Para caber", com o botão "Usar a sugestão" que preenche o campo).
  No painel, o quadro de custos mostra "Hoje" ao lado da melhor oferta barrada; na lista, ela aparece riscada.
  Anúncio marcado para não automatizar fica fora da guia "Para revisar" e da contagem (segue na guia "Não automatizados").
- Desconto próprio ativo vem do ML sem faixa de preço; `Ml::Sync::Promotions` guarda a faixa usual (20% a 95% do preço cheio)
  para o Lunna poder recriá-lo em outro preço (ajustar). Nas faixas, o preço arredondado a centavos sobe 1 centavo se a
  margem ficar um centésimo abaixo da mínima.
- **Ofertas barradas em qualquer anúncio** (pedido do usuário em 04/11/2026): no quadro "Ofertas deste anúncio", cada
  oferta barrada por uma regra do Lunna (margem, valor, aumento, relâmpago) aparece como "Barrada pela
  regra: …" com o botão "Aplicar mesmo assim" (mesma confirmação e registro do Histórico da aba Revisar), também nos
  anúncios "Na melhor". Nesses, um resumo no alto lista as barradas. Regras que o ML recusaria (`HARD_REASONS`) não têm
  o botão. A "melhor barrada" de Revisar não exige mais lucro que hoje.
- **Oferta cabível** (`review.fitting`, `PromotionEvaluator#fitting`): quando a melhor oferta está barrada, o Lunna
  procura outra promoção disponível que caiba nos limites (campanhas do ML primeiro) ou o desconto próprio (sempre
  avaliado: se o ML não listou a oferta, entra uma candidata com a faixa usual, 20% a 95% do preço cheio). Ela pode ferir
  a regra de aumento (`soft_reason`); nesse caso não é aplicada sozinha, mas aparece no painel
  (colunas "Hoje", "Melhor oferta barrada" e "Oferta cabível") e na lista, com o botão "Aplicar a cabível" (registra a
  regra ferida no Histórico).
- **Aplicar fora das regras** (só administradores, só em "Para revisar"): o painel tem "Aplicar mesmo assim" (a melhor
  oferta barrada no preço dela) e "Outro valor" (preço final em R$ ou % de desconto sobre o preço cheio, só nas ofertas
  de faixa, com margem e lucro aproximados na tela). A API recebe `force` e `price` em `POST .../apply`; o preço precisa
  ficar na faixa do ML e abaixo do preço cheio, e nem `force` passa o que o ML recusaria (encerrada, preço fixo do ML,
  acima do preço cheio, estoque para reservar). A regra ferida vai para `ml_promotion_actions.forced_reason` e aparece no
  Histórico ("mesmo assim: …"). Levar ao SKU/variações não vale aqui (cada anúncio segue as próprias regras).
- **Validade:** o quadro de custos mostra o período (início até o fim) em "Hoje" e na melhor oferta (ou barrada); a lista
  mostra as datas nas colunas da promoção atual e da melhor oferta, e a tabela de ofertas tem a coluna "Validade". Sem
  data na oferta, vale a da campanha (`ml_promotions`); desconto próprio a criar = 30 dias a partir de quando aplicar;
  relâmpago/oferta do dia candidatos = horário definido pelo ML ao entrar.
- **Limites por margem ou por valor** (`limit_mode`, um desabilita o outro): por margem, mínima e máxima em %; por
  valor, preço mínimo e máximo em R$ (oferta abaixo do valor mínimo não serve; nas de faixa o preço fica até o valor
  máximo; a margem mínima geral não vale nesse modo).
- **Margem mínima:** a do anúncio ou, sem ela, a geral de Configurações (`companies.min_margin_pct`). Oferta abaixo
  dela não serve. **Margem máxima** (opcional): a do anúncio ou, sem ela, a geral de Configurações
  (`companies.max_margin_pct`, "Margem máxima nas promoções"); sem nenhuma, não há teto. Com alvo na mínima, a máxima é
  só uma **barreira**; com alvo na máxima, a mínima é só piso. No relâmpago, o preço não passa do `price` que o ML manda
  na oferta (acima dele o ML recusa com `ERROR_CREDIBILITY_DISCOUNTED_PRICE`).
- **Melhor oferta:** descarta as dominadas (outra dá lucro igual ou maior, em reais sem centavos, com preço igual ou
  menor) e fica a mais perto do alvo (mínima por padrão) pelo **lucro por unidade em reais, sem os centavos**; empate →
  o menor preço (até 27/12/2026, na regra anterior, valia a margem % mais perto do alvo). Nas ofertas de faixa, o preço
  é o mais perto do alvo que respeita o piso e o teto. Preferência: primeiro as campanhas do
  Mercado Livre (e a promoção atual); o desconto próprio (`PRICE_DISCOUNT`, que o Lunna cria sem nome) só quando
  nenhuma delas cabe. Campanha do vendedor (`SELLER_CAMPAIGN`, criada com nome na Central) não é escolhida para entrar,
  só pela tela; o Lunna nunca cria campanha com nome. Depois do menor preço, o empate fica com a promoção atual, depois
  o desconto próprio, depois a que termina mais tarde. A promoção ativa entra como está hoje e, se for de faixa, também
  no preço da regra ("ajustar o preço da atual").
- **Trava de lucro e referência fixa da redução (retiradas em 27/12/2026):** na regra anterior, dentro dos limites,
  nenhuma oferta que reduzisse o lucro por unidade servia; com "Permitir reduzir o preço mesmo com redução da margem"
  (`companies.promo_allow_margin_drop` e `promo_margin_drop_tolerance`) a margem podia cair até a tolerância, medida
  desde 27/11/2026 contra uma referência fixa por anúncio (`ml_promotion_drop_refs`, `Painel::PromotionDropRef`, tarefa
  `promotions:init_drop_refs`). Tudo isso saiu com a regra anterior: as colunas e a tabela ficam no banco, sem uso, e o
  código pode ser recuperado pelo git. Hoje o alvo decide sozinho (ver "Melhor oferta").
- **Trocar por melhor × Baixar preço até o alvo (27/11/2026):** "trocar" só quando a melhor oferta aumenta o lucro por
  unidade; quando ela reduz o lucro (alvo na mínima) a situação é `baixar_alvo` ("Baixar preço até
  o alvo"), com filtro e contador próprios. O card de ganho (`switch_gain`) soma só ganhos reais; `to_lower`/`lower_loss`
  trazem a contagem e o valor das reduções. A linha mostra "−R$ x/un. para vender mais barato" e o botão "Baixar preço";
  a confirmação diz quanto o lucro por unidade cai. No Histórico e no relatório da rotina, troca/ajuste que reduziu o
  lucro aparece como "Baixou o preço até o alvo". A rotina age em `baixar_alvo` como em "trocar".
- **Começo da oferta:** só troca na hora se a nova já começou. Se a atual está valendo e a melhor começa depois, o
  anúncio continua na atual, entra na nova (`agendar`) e, se a atual ainda vale quando a nova começa, sai dela nessa
  hora (`Ml::PromotionsHandoffJob`, 5 minutos depois do início). Início = o da oferta ou, sem ele, o da campanha. Em empate de
  margem, a que já começou vence a que começa depois. Promoção programada (`pending`, o anúncio já entrou e ela ainda não
  começou) não conta como a atual nem é escolhida de novo; se o anúncio entra numa promoção tendo uma programada, sai
  desta quando a programada começar (cobre o intervalo entre o fim da atual e o início da programada).
- **Fora da escolha:** cupom (`SELLER_COUPON_CAMPAIGN`) e desconto no Pix (`BANK`), que somam no checkout, e anúncio
  sem custo.
- **Aplicar ao SKU:** grava os mesmos limites nos outros anúncios do mesmo SKU (`Painel::PromotionSettings`).
- **Aplicar às variações:** grava também nos anúncios das outras variações do produto (SKUs com o mesmo produto pai
  no Olist, `olist_products.parent_olist_id`).
- **Ao aplicar uma promoção**, "às outras variações" leva só o anúncio **equivalente** de cada variação
  (`PromotionSettings.counterpart_item_ids`: entre os anúncios do SKU irmão, o de título mais parecido com o deste); com
  "aos outros anúncios do SKU" marcado junto, vai a todos os anúncios das variações. Na confirmação, variações vem
  antes do SKU. Os limites e "não automatizar" seguem valendo para todos os anúncios das variações (`variation_total`).
- **Regras específicas do anúncio** (`rules_note`, texto livre até 2.000 caracteres): guardadas com os limites, mostradas
  na lista ("com regra própria") e no painel; a rotina automática não mexe em anúncio que as tenha.
- Mudar margens: só administradores.

## Aplicar no Mercado Livre (`Painel::PromotionActions`)
- Antes de agir, relê as ofertas do anúncio; só aplica oferta que serve pelas regras, salvo "aplicar mesmo assim" (acima).
- **Entrar:** `POST /seller-promotions/items/{id}?app_version=v2` com `promotion_id`, `promotion_type` e `deal_price` (faixa)
  ou `offer_id` (preço dado pelo ML: SMART, PRICE_MATCHING…); desconto próprio (`PRICE_DISCOUNT`) por 30 dias.
- **Sair:** `DELETE /seller-promotions/items/{id}?promotion_type=…&promotion_id=…` (ou `offer_id`).
- **Trocar** = sair da atual e entrar na nova; **ajustar o preço** = sair e entrar de novo na mesma. Se a entrada falhar
  depois de sair, tenta voltar para a anterior com o preço de antes e avisa se não conseguiu.
- Escrita sem retentativa automática (`Ml::Client#write`), para não aplicar duas vezes. Exceção: se o anúncio saiu da promoção
  e o ML recusou tanto a nova quanto a volta (ex.: "No candidates found for item" logo após sair), fica agendada uma nova
  tentativa em 1 hora (`PromotionActions#retry_later`), para o anúncio não ficar no preço cheio. Desde 04/11/2026 tenta
  de hora em hora até 6 vezes (`MAX_RETRIES`, contador `attempt` no alvo do `Ml::PromotionsApplyJob`), inclusive quando o
  anúncio já está sem promoção e o ML repete "No candidates found" (caso real: 12 de 16 variações do Stick Boca Rosa
  entraram na 1ª nova tentativa; 4 seguiram recusadas pelo ML, sem diferença no anúncio). Desde 26/11/2026 (pedido do
  usuário), antes disso tenta a cada 2 minutos por 20 minutos (`SHORT_RETRIES` = 10) e só então de hora em hora (até 6);
  cada tentativa fica no Histórico, e o preço escolhido na tela (cabível / outro valor) vai junto (`price` no alvo). Relâmpago e oferta do dia (pedem
  estoque reservado) entram com o estoque mínimo que o ML sugere (`stock`), se o anúncio tiver esse estoque.
- Histórico em `ml_promotion_actions` (tipo, origem, de/para, preço, margem, ganho, ok/erro, usuário).

## Não automatizar promoções
- No painel do anúncio (ou do produto), "Não automatizar promoções neste anúncio" (`ml_promotion_settings.automation_enabled
  = false`), com opção de levar às outras variações e aos outros anúncios do mesmo SKU (`PATCH .../automation`; só esse
  campo muda, os limites de cada anúncio ficam).
- Anúncio não automatizado: a rotina automática não mexe (registra a melhor oferta como sugestão), o lote e "levar ao
  produto" pulam. Só muda pela tela, um a um. Aparece com a marca "não automatizado" e na guia "Não automatizados".

## Catálogo
- A lista mostra em verde "Catálogo · com/sem sincronização" (anúncio de catálogo; sincronizado = ligado a um
  tradicional, `ml_items.item_relations`) e "Sincronizado com catálogo" no tradicional ligado. Mostra também Clássico ou
  Premium e as vendas (30 dias e total).
- **Filtro Catálogo** (guia "Catálogo", com "N perdendo"): só os anúncios de catálogo, com "Ganhando", "Dividindo o 1º
  lugar" ou "Perdendo" (lido de `/items/{id}/price_to_win` a cada 30 minutos em `Ml::Sync::CatalogStatus`, também na
  leitura manual e no início da rotina; campos `ml_items.catalog_*`). Perdendo: o preço para ganhar, quanto reduzir e a
  sugestão de promoção que chega nele (as de faixa no próprio preço alvo, as fixas já abaixo dele; prefere a que cabe nas
  regras, depois a de maior lucro), com margem e a regra que fere.
- **Incluir anúncios de catálogo na automatização** (Configurações → Promoções; `companies.promo_include_catalog`). Desligado
  (padrão): a rotina e o lote não mexem em anúncio de catálogo (`catalogo_fora`). Ligado: perdendo, a rotina aplica a
  sugestão no preço para ganhar se ela couber nas regras; depois de uma mudança, uma
  hora depois `Painel::CatalogCheck` confere no ML (`/items/{id}/price_to_win`) se está ganhando (`winning` ou
  `sharing_first_place`). Se não, volta ao preço anterior (a promoção de antes no preço de antes, com "aplicar mesmo
  assim", ou sai da promoção) e confere de novo depois de uma hora; sem ganhar ainda, fica em `ml_catalog_checks` como
  `analise_manual` e aparece no aviso "Catálogo para análise manual" da tela (com "Marcar como visto").

## Rotina automática (`Painel::PromotionRoutine`, `Ml::PromotionsRoutineJob`)
- **O que a rotina verifica (definido pelo usuário em 29/10):** só (1) anúncio que ficou sem promoção (acabou ou caiu):
  entra na melhor oferta que já começou (campanha do ML ou, se nenhuma couber, desconto próprio sem nome); e (2) campanha
  do ML mais atraente que a atual: troca, ou, se começa depois, entra nela e mantém a atual até lá. Também ajusta o preço
  da atual e vai para o desconto próprio quando nenhuma campanha cabe (só se baixar o preço). Não troca por campanha do
  vendedor e não mexe em anúncio com promoção programada (`pending`): o intervalo entre o fim da atual e o início da programada é coberto na própria rotina do dia
  em que a atual acabar. Ajustes finos ficam para a tela e o lote.
- **Oferta cabível automática (pedido do usuário em 03/11/2026):** anúncio "para revisar" com oferta cabível (cabe nos
  limites; `PromotionEvaluator#fitting`), mesmo com a melhor barrada, é aplicado pela rotina sem esperar confirmação:
  - sem regra ferida: aplica na hora ("Em vigor");
  - ferindo só a regra de aumento (aumentaria o preço com a promoção atual valendo): fica **programada** para quando a
    atual acabar (`Ml::PromotionsApplyJob` no fim dela + 5 min, com `force`); o registro é `agendar` com `effective_at`.
    Já programada (mesma oferta, `effective_at` futuro) não programa de novo. Atual sem data de fim: não programa;
  - "não automatizar" e catálogo fora da automação seguem as regras de sempre. (Até 27/12/2026, na regra anterior, a
    cabível que feria a trava de lucro não era aplicada e o anúncio com regra própria em texto era pulado.)
  Aplicação que deu certo depois (tela ou lote) substitui a programada: a tarefa marcada só para aquele anúncio
  (cabível programada e novas tentativas) é descartada, e "Programado" / "já programada" passam a ignorar o registro
  `agendar` antigo (`MlPromotionAction.pending_schedules`, desde 26/11/2026).
  A checagem "oferta cabível já programada" só conta agendamentos reais: até 04/11/2026 o registro de uma **simulação**
  contava, e a rotina pulava o anúncio sem criar a tarefa (23 anúncios na rodada de 04/11)
- `config/recurring.yml` dispara o job a cada hora cheia (`0 * * * * America/Sao_Paulo`); o job roda para cada conta
  ativa cuja empresa ligou a rotina e escolheu aquela hora e aquele dia da semana (`companies.promo_routine_enabled`,
  `promo_routine_mode`, `promo_schedule_hour` 0–23, `promo_schedule_days` 0 = domingo … 6 = sábado; `Company#promo_due?`).
  Tudo isso muda em Configurações → Promoções (link "Configurar promoções" no alto da seção; liga/desliga, Simulação/Aplicação real, horário e dias, com
  "Todos os dias"); saiu de Configurações em 29/10.
- **Simulação** (`simulation`): relê a Central, calcula a melhor oferta de cada anúncio com as mesmas regras da tela e
  só registra o que faria. **Aplicação real** (`apply`): aplica pela mesma `Painel::PromotionActions` da tela.
- Age em: trocar, sem promoção (inclui promoção que acabou ou caiu), acima da máxima e abaixo da mínima com oferta que
  serve. Não mexe em: na melhor, sem custo, para revisar (registra a regra), automação desligada e **anúncio com regra
  própria em texto** (a rotina não interpreta texto; registra o motivo).
- Relâmpago e oferta do dia entram reservando o estoque que o ML sugere (`stock.min` da oferta); só servem se o anúncio
  tiver esse estoque disponível.
- Cada execução fica em `ml_promotion_runs` (modo, origem, totais) e cada anúncio em `ml_promotion_actions` (`run_id`,
  antes e depois: preço, margem, lucro, período de cada promoção `from_start/from_finish/to_start/to_finish`, e
  `effective_at` quando a mudança passa a valer depois). Na lista do antes e depois, cada mudança mostra **"Em vigor"**
  (aplicada na hora) ou **"Programada"** (com a data em que passa a valer: a nova começa depois ou espera a atual
  acabar) e o período de cada promoção; o CSV traz as mesmas colunas. Aba "Rotina automática" em Promoções: lista as execuções e, no topo de cada uma, o **Resumo da rodada** em frases (`highlights`: avaliados, entraram e quantos estavam sem promoção, trocaram, ajustaram, programados, sem mudança, revisar, fora da automação e recusas do ML; pedido de 05/11/2026); mostra o antes e o
  depois e exporta CSV; "Simular agora" (administrador) roda uma simulação na hora.
- Precisa do Lunna ligado no horário escolhido (computador com Docker, ou servidor).

## Dados e atualização
- `Ml::Sync::Promotions`, dentro da sincronização do ML, a cada **1 hora** (`PROMOTIONS_EVERY`): promoções da conta
  (`/seller-promotions/users/{id}`) e ofertas de cada anúncio ativo (`/seller-promotions/items/{id}`, 3 em paralelo,
  cerca de 2 minutos para 300 anúncios). Anúncio com erro mantém as ofertas anteriores. O botão "Atualizar do
  Mercado Livre agora" (administrador) roda `Ml::PromotionsSyncJob`.
- A Central responde 409 ("internal capacity constraints") sob carga; `Ml::Client` tenta de novo em leitura.
- Tabelas: `ml_promotions`, `ml_promotion_offers` (uma linha por anúncio e oferta, trocadas a cada leitura),
  `ml_promotion_settings`; `ml_accounts.promotions_synced_at`.

## Arquivos
**Front (`lunna-web`)**
- `app/pages/promocoes.vue` → `app/components/promocoes/simples/PromocoesSimples.vue` (linha `PromoRowSimples.vue`),
  painel do anúncio `app/components/promocoes/novo/PromoPanelNovo.vue` (`usePromotionPanel.ts`), rodadas
  `PromotionRoutinePanel.vue`; Configurações › Promoções em `components/settings/PromocoesTab.vue` +
  `components/promocoes/PromotionAutomationCard.vue`. As telas da regra anterior (`PromocoesNovo`, `PromocoesClassico`,
  `PromoRowNovo`, `PromotionRow`, `PromotionItemPanel`) saíram em 27/12/2026 (recuperáveis pelo git)
- `app/composables/usePromotions.ts`, `app/lib/promotionsClient.ts`, `app/types/promotions.ts`

**API (`lunna-api`)**
- `app/controllers/promotions_controller.rb` (`GET /api/promotions`, `GET /api/promotions/items/:item_id`,
  `PATCH /api/promotions/items/:item_id/settings`, `GET /api/promotions/export`, `POST /api/promotions/sync`)
- `app/services/painel/promotions_query.rb`, `promotion_evaluator.rb`, `promotion_settings.rb`, `promotion_actions.rb`
- `app/services/ml/sync/promotions.rb`, `app/jobs/ml/promotions_sync_job.rb`, `promotions_apply_job.rb`; cliente em
  `app/services/ml/client.rb` (`join_promotion`, `leave_promotion`)
- Rotas novas: `POST /api/promotions/items/:item_id/apply`, `POST .../leave`, `POST /api/promotions/apply_best`,
  `GET /api/promotions/actions`
- Migrations `20261027150001_create_ml_promotions.rb`, `20261027160001_add_max_margin_to_companies.rb`,
  `20261027160002_create_ml_promotion_actions.rb`

## Pendências
- Fase 2 testada no ML real em 2026-10-27 (2 trocas feitas pela tela). Exige o app do ML com permissão de **leitura e
  escrita em Ofertas/Promoções** (DevCenter); só leitura dá 403 do PolicyAgent, e a tela avisa.
- Rotina automática: em APLICAÇÃO REAL desde 2026-10-29 (LUNNA_SHOP, 03:00, todos os dias); primeira rodada real feita
  pela tela em 29/10 (107 aplicados).
- Redução de tarifa do PRICE_MATCHING: confirmar como o ML informa; hoje a conta usa a tarifa de `listing_prices`.
- Ofertas relâmpago: entram reservando o estoque mínimo do ML e só com "Autorizar a adesão de Oferta Relâmpago".
- Frete quando a promoção cruza R$ 79: hoje usa o frete do preço cheio.

## Preço não crível (08/11/2026)

Recusa `ERROR_CREDIBILITY_DISCOUNTED_PRICE`: o ML não aceita promoção com preço acima do menor preço praticado nos últimos
30 dias (vendas e preço mostrado nas promoções). Depois da primeira recusa, a rotina (`PromotionRoutine#credibility_block`)
não insiste: manda para revisar com o menor preço, o preço que o ML aceitaria e a data em que a trava sai (30 dias depois
da última vez nesse preço). Vale para todos os anúncios (regra do usuário). Erro 500 do ML é instabilidade.

## Para revisar: rodada em que entrou (12/11/2026)

- Cada anúncio em "Para revisar" mostra a rodada (aplicação real) em que entrou: a mais antiga de uma sequência sem
  interrupção de rodadas que o mandaram para revisar ou programaram a troca, até a última; junto, o que a última rodada
  disse dele (ex.: "troca programada para 29/11"). Sem essa sequência: "Depois da rodada de dd/mm" (entrou por mudança
  de preço, custo, oferta ou regra depois da última rodada).
- A guia abre ordenada por essa rodada, da mais recente para a mais antiga (`sort=review_round`, `dir=desc`); clicar em
  "Situação · rodada" inverte para crescente.

## Status "Programado" (15/11/2026, pedido do usuário)
- Anúncio em que nenhuma oferta cabe hoje, mas a automação já programou a troca para quando a promoção atual acabar (ação
  `agendar` com `ok` e `effective_at` no futuro), sai de "Para revisar" e vai para a guia **Programado**, com a promoção,
  o preço e a data da troca (`row[:scheduled]`, `Painel::PromotionsQuery#scheduled_by_item`). O card "Para revisar" conta
  só os que precisam de decisão e diz quantos já estão programados.
- A rotina trata "programado" como antes (`PromotionRoutine`: confere de novo a cabível; se a troca já está marcada, pula).
- Em 15/11/2026: 101 anúncios antes em "Para revisar" → 28 para revisar e 73 programados (Black Friday até 01/12).
- Próximas ideias para avaliar depois: respeitar a trava do "preço não crível" do ML e permitir aumento de preço só para
  voltar à margem mínima.

## Status "Mínima inalcançável" (15/11/2026, pedido do usuário)
- Quando nenhuma oferta cabe e nem o preço cheio (sem promoção) atinge a margem mínima do anúncio
  (`PromotionEvaluator#min_unreachable?`), o anúncio sai de "Para revisar" e vai para a guia **Mínima inalcançável**.
- Regra (a de sempre: chegar o mais perto possível da mínima): a rotina deixa o anúncio na oferta de **maior margem**
  (`closest_to_min`: campanhas do ML primeiro, depois o desconto próprio), com promoção ativa. Se ela subiria o preço com a
  promoção atual valendo, fica programada para o fim da atual. Se a atual já é a mais perto, não mexe.
- Prejuízo em qualquer oferta (margem ≤ 0, ex.: pincéis Boca Rosa): **fica como está** (decisão do usuário).
- Na tela: mínima, margem do preço cheio e a oferta mais perto (`row[:unreachable]`); total da rotina `inalcancavel`.
- Em 15/11/2026: "Para revisar" 28 → 14; 18 com mínima inalcançável (11 com prejuízo em qualquer oferta).

## "Ciente, nada a ser feito" em Para revisar (18/11/2026, pedido do usuário)
- Botão na guia "Para revisar" (só administradores): o anúncio sai da guia, do card e da contagem na hora
  (`ml_promotion_settings.review_dismissed_at` / `review_dismissed_by_id`; `PATCH /api/promotions/items/:item_id/review_dismissed`,
  `dismissed: false` desfaz). Os dispensados ficam no filtro `status=revisar_ciente` (contagem `counts.revisar_ciente`).
- Qualquer ação que deu certo num anúncio de "Para revisar" (aplicar mesmo assim, aplicar a cabível, outro valor, sair,
  mudar os limites) também o tira da guia na hora, mesmo que ele siga fora das regras (`PromotionsController#dismiss_if_reviewing`).
  Ação recusada pelo ML não tira.
- A marca vale enquanto o anúncio estiver em "Para revisar": quando ele sai (passa a caber, é programado, mínima
  inalcançável…), `PromotionsQuery#expire_review_dismissals!` apaga a marca ao listar e, se voltar a precisar de revisão
  depois, ele reaparece. A rotina automática não muda: continua avaliando o anúncio normalmente.

- **26/11/2026 — "Aplicar a cabível" / "Aplicar mesmo assim" na promoção atual não chegava ao ML:** o corpo manda
  `action: "editar_preco"`, mas o controller lia `params[:action]`, que no Rails é sempre o nome da ação (`"apply"`).
  Toda edição de preço da promoção atual voltava "Nenhuma oferta deste anúncio respeita a margem mínima" sem registro no
  Histórico. Agora a ação vem de `request.request_parameters["action"]`. Atenção: ajustar o preço de um desconto próprio
  é sair e entrar de novo; o ML às vezes responde "No candidates found" por alguns minutos depois da saída (o anúncio
  fica no preço cheio até a nova tentativa).

## Regra de escolha e tela (09/12/2026, pedido do usuário; a única desde 27/12/2026)

Criada em 09/12/2026 como "regra Simples", ao lado da "Anterior" (escolha em Configurações › Promoções,
`companies.promo_engine`). Em 27/12/2026, a pedido do usuário, a regra anterior saiu do Lunna: não há mais escolha, a
tela não cita o nome da regra, e `promo_engine`, `promo_allow_margin_drop`, `promo_margin_drop_tolerance` e
`promo_allow_price_increase` saíram da API (parâmetros, payload, configurações por conta e validações). As colunas, a
tabela `ml_promotion_drop_refs` e os valores gravados ficam no banco, sem uso; o código antigo pode ser recuperado pelo
git. A regra (`Painel::PromotionEvaluator`):
- sem trava de lucro e sem tolerância (o alvo decide): enquanto a promoção atual vale, só troca ou ajusta se BAIXAR o
  preço e couber nos limites; o que subiria o preço espera a atual acabar;
- melhor oferta: descarta as dominadas (lucro igual ou maior com preço igual ou menor), depois a mais perto do alvo pelo
  lucro por unidade em reais sem os centavos; empate → menor preço; campanhas do ML primeiro, desconto próprio por último;
- a rotina também ajusta o preço da atual e vai para o desconto próprio quando nenhuma campanha cabe;
- "Fica no preço cheio" (`preco_cheio`): nenhuma oferta cabe e o preço cheio cabe nos limites → nada a fazer;
- opções novas: limites do produto valem para variações e SKU (`promo_limits_follow_product`, `only_this` = exceção),
  limite com data por anúncio (`ml_promotion_settings.temp_*`), teto de desconto (`promo_max_discount_pct`), renovar o
  desconto próprio (`promo_renew_own_discount`: a rotina programa a escolha para 5 min depois do fim dele);
- tela: `PromocoesSimples` (Resumo, Anúncios, Histórico), `GET /api/promotions/overview`, `summary.needs_you`;
- a comparação "hoje × proposta" (`Painel::PromotionEngineCompare`) saiu junto com a regra anterior (27/12/2026).

Trava de escrita por ambiente: `LUNNA_ML_PROMO_WRITES=off` (no local, desde 09/12/2026) faz entrar/sair/trocar/programar só
registrarem "simulado", força a rotina para simulação e desliga a checagem de hora em hora (`Ml::Client.promo_writes_blocked?`).

### Precisa de você, Ciente e Resolvido (09/12/2026, pedidos do usuário)
- **Uma fonte só:** `PromotionsQuery#attach_needs!` grava em cada anúncio `needs` (`limites` = nenhum preço cabe nos
  limites, `sem_custo`, `prejuizo` = mínima inalcançável com prejuízo em qualquer oferta, `regra_texto` = regra própria
  em texto sem limite com data valendo, `catalogo` = aviso de catálogo para análise manual). Daí saem o card do Resumo
  (`summary.needs_you`, `total` = anúncios distintos), o contador da guia, os filtros (`status=precisa_voce` e
  `precisa_<tipo>`, contagens em `counts`) e os selos. Até 09/12 o filtro contava só `para_revisar` e divergia do card.
- **Anúncios › Precisa de você** tem os subfiltros por tipo; cada item do card do Resumo abre o seu (todos com "Ver").
- **"Ciente, nada a ser feito"** (limites impossíveis e prejuízo): `ml_promotion_settings.review_dismissed_promo` guarda a
  promoção do anúncio na hora (`PromotionsQuery.promo_key` = tipo:id:fim, ou `sem_promocao`); a marca sai sozinha quando
  a promoção muda. Marcas antigas (sem a promoção) seguem a regra anterior. Filtro "Ciente" com "Voltar a mostrar".
- **"Resolvido, aplicar promoção"** (sem custo): `POST /api/promotions/items/:id/cost_resolved` →
  `Painel::PromotionCostResolved`: relê o anúncio; sem custo ainda, avisa ("aguarde até 3 minutos") e não aplica; com
  custo, aplica a melhor oferta (`PromotionActions.apply`; no ambiente sem escrita, simulado). A tela avisa antes de
  confirmar que o custo leva até 3 minutos para chegar do ERP.
- **Outras variações:** Ciente, Voltar a mostrar e Resolvido abrem a caixa "Só este / Aplicar a todas (N)" com as
  variações do mesmo produto na mesma situação (`also_item_ids` nos dois endpoints).

### Regras em texto livre retiradas (09/12/2026, decisão do usuário)
- O campo "Regras específicas deste anúncio · texto livre" saiu da tela, o selo "Regra em texto" e o tipo `regra_texto`
  de "Precisa de você" também; a rotina não pula mais anúncio por causa do texto (até 27/12/2026 a regra anterior ainda
  pulava). O "Limite com data" faz esse papel.
- A coluna `ml_promotion_settings.rules_note` fica **sem uso** (não apagada).
- No banco local, os 26 textos (todos vencidos em 07/12/2026) foram apagados; cópia em
  `relatorios/promocoes-simples/regras-texto-apagadas.csv` (pasta do projeto, fora do git).
- **Antes de publicar em produção:** conferir se há textos em produção ainda não vencidos
  (`MlPromotionSetting.where.not(rules_note: [nil, ""])`); convertê-los em "Limite com data" e só então limpar, com ordem
  do usuário.

### Ciente no catálogo e botões nos cards (09/12/2026)
- "Ciente, nada a ser feito" vale também para **Catálogo para análise manual** (`row[:catalog_alert]`), com a mesma regra
  (some enquanto durar a mesma promoção; filtro "Ciente" com "Voltar a mostrar"; caixa das outras variações).
- Detalhe do anúncio: cada botão fica no card da oferta a que se refere ("Aplicar a melhor oferta" no card da melhor,
  "Aplicar mesmo assim" no da barrada, "Aplicar a cabível" no da cabível, "Sair da promoção" no de hoje; na lista de
  barradas e na tabela de ofertas, o botão fica junto do nome da oferta).
