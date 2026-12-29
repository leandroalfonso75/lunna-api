# Ads

Campanhas e anúncios de publicidade (**Product Ads**) do Mercado Livre dos últimos **3 meses**, com as métricas que a API entrega.

## O que mostra
- **Período:** Hoje, Ontem, 7, 30, 60 dias, 3 meses ou datas escolhidas (a API do Mercado Livre limita a consulta a 90
  dias). Campanhas, resumo e gráfico saem dos dados diários guardados; "Hoje" é atualizado a cada 30 minutos.
- **Resumo (8 cartões):** investimento, vendas por Ads, ACOS, ROAS, cliques, impressões, conversão e vendas sem Ads
  (orgânicas). Cada cartão compara com o período anterior de mesmo tamanho, quando há dados (▲/▼ verde ou vermelho
  conforme subir seja bom ou ruim).
- **Gráfico:** vendas por Ads e investimento, dia a dia.
- **Aba Campanhas:** nome, situação, estratégia, investimento, vendas, ACOS (com a meta da campanha), ROAS, cliques,
  CTR, CPC, conversão e orçamento diário. Ao lado do investimento, "Qtde Vendas c/Ads" (unidades atribuídas ao Ads,
  diretas + indiretas: `units`) e, ao lado de Vendas por Ads, "Qtde Vendas s/Ads" (unidades orgânicas dos anúncios da
  campanha: `organic_units`), como o ML informa (quantidade de unidades, não de pedidos). As mesmas duas colunas aparecem na lista de anúncios (aba Anúncios e "Ver os anúncios ativos desta campanha"), ordenáveis (`sort=units` / `organic_units`; pedido de 04/11/2026). O ACOS fica verde dentro da meta, amarelo até 20% acima e vermelho acima disso.
  **Orçamento diário** = o configurado na campanha (`budget`, o que o Seller Center mostra); o `daily_budget` do ML é o
  teto do dia (pode passar do configurado) e vai como `daily_cap`. Campanha que o ML deixa de devolver numa leitura
  completa sem erro fica `removed` ("Removida no ML") e sai do orçamento ativo (caso "11.11", 02/11/2026).
  Ao clicar abre a configuração (metas, orçamento, datas), o resultado (vendas diretas, indiretas e orgânicas) e um
  gráfico por dia, com o atalho "Ver os anúncios ativos desta campanha" (abre a aba Anúncios já filtrada pela campanha e
  por "Ativos"). Abaixo dos três cards fica a **Evolução semanal** (ver abaixo).
- **Aba Anúncios:** os anúncios em campanha, **agrupados pelo anúncio pai** (ver abaixo), com foto, coluna
  **Campanha**, investimento, vendas, ACOS, ROAS, unidades, cliques e impressões. Filtros por campanha, situação (ativo/pausado),
  desempenho e busca por título, código ou SKU; ordenação por qualquer coluna; totais do filtro no rodapé.
- **Sinais por anúncio:** "Gastou e não vendeu" (investimento ≥ R$ 10 e nenhuma unidade), "ACOS acima da meta" (mais de
  20% acima da meta da campanha) e "Dentro da meta".

## Contas (feitas na API, nunca somadas entre campanhas)
`ACOS = investimento ÷ vendas por Ads × 100`, `ROAS = vendas ÷ investimento`, `CTR = cliques ÷ impressões × 100`,
`CPC = investimento ÷ cliques`, `conversão = unidades vendidas por Ads ÷ cliques × 100`. Implementado em
`Painel::AdsQuery`. Os totais de uma campanha e do resumo vêm da soma dos dias. Os dos anúncios vêm das janelas guardadas
de 7, 30 e 90 dias; os outros períodos (Hoje, Ontem, 60 dias e datas escolhidas) são consultados no Mercado Livre na
hora, em cerca de 4 segundos, e ficam 5 minutos em cache. Se o Mercado Livre não responder, a tela avisa.

**Desde 27/11/2026 (pedido do usuário, divergência do MLB7410035586):** na lista de anúncios, investimento, cliques,
impressões, vendas atribuídas e receita (e com eles ACOS, ROAS, CTR, CPC) vêm da soma das linhas diárias do período
(`ml_ad_item_dailies`, as mesmas que a seção Vendas usa no Custo Ads), para o gasto bater sempre entre as duas telas.
Antes vinham do total pronto do ML gravado na última leitura, que ficava horas defasado (ex.: R$ 43,30 gravado às 19:05
x R$ 46,26 nas linhas relidas às 21:27). Se algum dia do período ainda não foi lido (`ml_ad_day_syncs`), a lista usa o
total do ML, sem misturar (`daily: false`). A divisão orgânica/direta/indireta continua a do ML.
Colunas novas: **Vendas reais** (unidades vendidas do anúncio no período, pedidos não cancelados, mesmo critério de
Vendas) e **Ads por venda real** (investimento ÷ vendas reais, o mesmo rateio do Custo Ads de Vendas). A coluna de vendas
do ML passou a se chamar **Vendas atribuídas (ML)**, com a explicação na tela: o ML credita ao anúncio patrocinado vendas
que podem ser de outro anúncio da mesma família (no caso, o de 220V), pedidos cancelados e compras indiretas de outros
produtos. A regra de Custo Ads por venda de Vendas (confirmada em 11/11) não mudou.

## Agrupamento pelo anúncio pai (27/12/2026, pedido do usuário)
No Mercado Livre não dá para pôr só algumas variações numa campanha: entra o anúncio pai inteiro, com todas as variações.
Cada variação é um anúncio MLB próprio e o pai é a família (`ml_ad_items.family_id`; ex.: a Base Stick com 50 tons).
- A lista de anúncios (`GET /api/ads/items`, `Painel::AdsQuery#items`) traz **uma linha por pai e campanha**
  (`group: true`, `key` = `família:campanha`, `variations_count`, `variations`) com as métricas somadas das variações; ACOS,
  ROAS, CTR, CPC, conversão e Ads por venda real são recalculados sobre as somas, nunca somados. O título é o
  `family_name` (ou o da variação), a situação é "Ativo" se alguma variação está ativa, senão "Pausado".
- A campanha faz parte da chave porque o anúncio de catálogo da mesma família pode estar em outra campanha.
- Anúncio sem família ou com uma variação só (na campanha) continua linha simples (`group: false`, `variations: []`).
- Ordenação, filtros (situação, desempenho), busca, paginação, totais e contadores valem por pai (`total` = linhas;
  `ads_total` = anúncios dentro delas). A busca por MLB, SKU (`Painel::ItemSkus`) ou título de uma variação encontra o
  pai, devolve as variações encontradas em `matched_item_ids` (primeiro na lista) e a tela já abre o pai nelas; o nome
  ou o código da família encontra o pai inteiro. As métricas do pai são sempre as de todas as variações.

## Coluna Campanha (29/12/2026, pedido do usuário)
A lista de anúncios tem a coluna própria **Campanha** (antes o nome aparecia só embaixo do título), ordenável
(`sort=campaign`: nome em ordem alfabética, Z-A no descendente; dentro da campanha, maior investimento primeiro). A linha
do anúncio pai mostra a campanha dele (o pai inteiro fica numa campanha só). Quando a mesma família também está em
outra campanha (ex.: o anúncio de catálogo), a linha avisa "também em: …" (`other_campaigns`, calculado sobre todos os
anúncios da conta, mesmo com o filtro de campanha). Campanha pausada ou removida aparece com a situação ao lado do nome.

## Evolução semanal da campanha (27/12/2026, pedido do usuário)
`GET /api/ads/campaigns/:id/weekly` (`Painel::AdsWeekly`), lido só quando a campanha é aberta na tela; em "Todas as
contas" usa a conta dona da campanha.
- **Semanas fixas**, independentes do período do topo: 4 semanas de 7 dias terminando hoje ("28 / 21 dias", "21 / 14
  dias", "14 / 7 dias", "7 / 0 dias", com as datas) e o **Total 28 dias**.
- Em cada célula: investimento, vendas por Ads, ACOS, ROAS e **TACOS**, e a seta ↑/↓ do investimento contra a semana
  anterior (a 1ª semana compara com a semana antes dela). O fundo vai do azul claro ao forte conforme o investimento.
- **Primeira linha: a campanha inteira** (`ml_ad_daily_metrics`, as mesmas linhas da lista de campanhas). Abaixo, uma
  linha por anúncio da campanha agrupada pelo pai (expande para as variações), com foto, MLB, SKU, título e conta. Os
  anúncios usam `ml_ad_item_dailies` com o `campaign_id` da campanha (só o gasto feito nela); a soma dos anúncios pode
  diferir alguns reais da linha da campanha quando o próprio ML devolve números diferentes nas duas leituras.
- **TACOS** = investimento ÷ faturamento total dos anúncios na semana (Ads + orgânico), pelas vendas reais da seção
  Vendas (pedidos não cancelados, quantidade × preço unitário). Um anúncio só conta numa semana em que esteve na
  campanha (teve gasto nela, ou não teve gasto em nenhuma campanha e está nela hoje). Sem faturamento na semana, ou sem
  nenhum pedido lido nas 4 semanas (`tacos_available: false`), o TACOS fica "—".
- `days_missing`: dias das 4 semanas cujo gasto por anúncio ainda não foi lido; a tela avisa.

## Análise (aba "Análise", `Painel::AdsAnalysis`, `GET /api/ads/analysis`)
Ferramenta de decisão baseada no plugin "Agente ads ml" (referência, não cópia). **Só recomenda**: nunca altera campanha;
a execução é no Seller Center. Decisões do usuário (30/10): só recomendar; janela de 7 dias; até 7 ações; TACOS alvo 3% a 4%.
- **Janela:** os últimos 7 dias fechados (o dia corrente consolida às 10:00) e os 7 anteriores para comparar; 30 dias
  para maturação. Anúncios: `ml_ad_item_dailies`; orgânico: `ml_ad_daily_metrics.organic_amount`; leilão: `ml_ad_campaigns.auction`.
- **Unidade:** a família (`family_id`); um produto com 4 anúncios não são 4 produtos.
- **Saúde:** investimento, receita por Ads, ROAS, ACOS, **TACOS** = investimento ÷ (receita por Ads + orgânica), share de
  Ads, cada um contra os 7 dias anteriores. TACOS: até 4% ok, até 6% atenção, acima ruim.
- **ROAS de Equilíbrio** por família = 100 ÷ margem bruta (%), com `Painel::ItemEconomics` (custo Olist/manual, tarifa,
  frete, imposto, despesas). Sem custo, não se afirma lucro (fica "—"). Referência das fontes sem custo: 3,33.
- **Regras da casa** (declaradas na tela): 30 cliques para julgar conversão, 500 impressões para CTR; gasto relevante
  ≥ R$ 10; anúncio com menos de 30 dias e família com amostra insuficiente são **intocáveis** (não entram em sinal nem fila).
- **Sinais por família:** `saiu_do_ar_com_historico` (hold/delegated/revoked com receita), `gasto_sem_receita`,
  `impressao_sem_clique`, `abaixo_do_equilibrio` (só com receita > 0), `familia_com_multiplos_anuncios_ativos` (verba no
  pior ROAS), `capa_suspeita` (sem selo de imagem, CTR abaixo da média da conta com amostra), `idle_recomendado`,
  `exposicao_perdida_por_orcamento` (≥ 20%) e `_por_ad_rank` (≥ 50%) só quando a campanha tem uma família ativa (share
  exato); com várias famílias, esses dois viram itens no nível da campanha.
- **Fila ("O que mexer agora"):** classes em ordem: destravar receita parada → estancar desperdício → corrigir alocação
  → abrir verba onde há retorno (só com ROAS ≥ equilíbrio) → ganhar posição → ajuste fino; dentro da classe, por valor em
  jogo. Até `max_actions` (7); o resto vai para "próxima rodada"; sem valor estimável vai para "observar". Cada item: uma
  ação, evidência em números, o que checar antes (estoque, reputação, preço) e prazo de reavaliação. Fecha com a linha do
  TACOS e a direção esperada.
- **Leilão por campanha:** aparece / perde por orçamento / perde por classificação (somam 1), `acos_benchmark` contra o
  ACOS praticado, ROAS Objetivo e equilíbrio (o maior das famílias ativas).
- **Diagnóstico** (`Painel::AdsDiagnosis`, `GET /api/ads/diagnosis?family=` ou `?campaign_id=`): bloqueadores primeiro
  (fora do ar com histórico, amostra), depois a árvore por sintoma (gasta e não vende, CTR baixo, clica e não compra,
  ROAS caiu, abaixo do equilíbrio, vários ativos, possível canibalização; na campanha: perde por orçamento, perde por
  classificação, não gasta o orçamento). Devolve veredito em uma frase, evidência, descartados, o que fazer em ordem com
  prazo, o que não fazer e incerteza.
- **Decisões** (`ml_ad_decisions`, `POST /api/ads/decisions`, `DELETE /api/ads/decisions/:id`, só administradores): cada
  item da fila pode ser marcado como feito ou ignorado; o "antes" é gravado na hora e o "depois" (7 dias fechados
  seguintes, parcial até completar) fica gravado.
- **Histórico de Ações** (guia dentro de Análise, regras do usuário em 10/11/2026; `history` e `ignored` da análise,
  `PATCH /api/ads/decisions/:id` com `op=aguardar|arquivar`, colunas `review_at`, `archived_at`, `follow_ups`):
  - **Ignorar** tira a sugestão (mesma chave e sinal) da Análise por 15 dias (`MlAdDecision::IGNORE_DAYS`); depois volta
    só se o problema seguir. Vale também para sugestões de Estrutura.
  - **Feito** leva para o Histórico de Ações; a revisão é no 8º dia (`review_at` = decidido + 7 dias). Até lá o mesmo
    sinal não volta à fila.
  - **Na revisão** o card mostra a evolução (antes, 1ª semana depois, últimos 7 dias, média por dia desde a alteração) e
    todas as sugestões atuais do mesmo anúncio/campanha (saem da fila e ficam no card, com "o mesmo problema continua"
    quando é o sinal já tratado). Botões: "Aguardar mais 7 dias", "Arquivar" e, em cada sugestão, "Marcar como feito"
    (registra em `follow_ups` da mesma ação, `parent_id`, e a revisão volta para +7 dias) e "Ignorar" (15 dias).
  - **Arquivar** tira do histórico; se o problema seguir, a sugestão volta para a Análise.
- **Estrutura de campanhas** (`Painel::AdsStructure`, bloco "Estrutura de campanhas", chave `structure` da análise; só
  recomendação, a execução é no Seller Center). Montada como **uma rodada semanal coerente** (regras do usuário em
  03/11/2026, depois de conflitos entre sugestões): cada sugestão é lançada num razão por campanha (orçamento e ROAS
  Objetivo antes → depois, `plan.campaigns`) e só entra se não conflitar com o que a rodada já mudou.
  - **Rodada e travas:** decisão "Feito" (fila ou estrutura) trava a família/anúncio e as campanhas envolvidas por 7 dias
    (aprendizado do ML e janela do "depois"); as campanhas do momento da decisão ficam em `before.campaign_ids`, então a
    trava continua mesmo depois que o anúncio muda de campanha. `round`: `cadence_days` 7, `last_round_at` (último
    "Feito" de estrutura), `next_round_on` (+7 dias) e `locked` (campanha + `until_on`). Uma mudança estrutural por
    campanha por rodada; até 7 sugestões por rodada, por valor (o resto em `next_round`).
  - `dividir`: campanha ativa livre com ≥ 3 famílias, gasto relevante e leilão consistente perdendo ≥ 50% por
    classificação ou ≥ 20% por orçamento; família só nessa campanha, com **equilíbrio real** (custo conhecido; nunca a
    referência 3,33), ≥ 25% do gasto, ROAS ≥ equilíbrio e amostra de conversão. A origem fica com o que as outras
    famílias gastam de fato (média diária, arredondada para cima em R$ 5) e mantém o ROAS Objetivo; a exclusiva recebe o
    resto (ou o gasto real da família, se maior: a diferença é dinheiro novo, `new_money`). ROAS Objetivo da exclusiva:
    começa 20% abaixo do menor entre o praticado e o da origem e desce até 20% por semana; piso = equilíbrio × 1,35
    (`roas_floor`, ≈ 5% de lucro depois do Ads).
  - `mover`: família com sinal `abaixo_do_equilibrio` (equilíbrio real) numa campanha livre cujo ROAS Objetivo é menor
    que equilíbrio × 1,35 → campanha de rentabilidade com ROAS Objetivo 1,5× o equilíbrio, levando o gasto dela.
  - `ativar`: anúncio fora de campanha (`idle`) com custo conhecido, margem positiva, estoque ≥ 10 e (≥ 3 vendas orgânicas
    em 30 dias ou recomendado pelo ML); família que já tem anúncio ativo não ganha outro (nem dois na mesma rodada).
    Destino: a exclusiva da mesma família criada nesta rodada; senão uma campanha ativa livre do mesmo `domain_id` cujo
    ROAS Objetivo ≥ 1,2× o equilíbrio do anúncio (vale o ROAS da campanha, sem ROAS por anúncio); senão exclusiva só se o
    orçamento for ≥ R$ 5 (ROAS 2× o equilíbrio, mín. 3,3). Orçamento = receita diária orgânica × TACOS 3,5% (mín. R$ 1);
    valor = +27% das vendas em 7 dias (média citada pela plataforma).
  - **Não há "reativar":** anúncio pausado na publicidade foi pausado pelo vendedor (estoque, preço, venda no prejuízo
    para girar caixa) e não é sugerido.
  - `reduzir`: só quando o total depois da rodada passa do limite: campanha livre com ROAS abaixo do equilíbrio cede
    só o necessário (até metade do orçamento).
  **Limite diário** (`companies.ads_daily_budget_max`, Configurações → Ads) sobre o total das campanhas depois da rodada:
  dinheiro novo que não cabe fica `within_limit: false` (e sai do razão); se uma redução libera verba, passa a caber "só
  com a redução". Sem limite informado, o plano avisa (`plan.note`).
  **Tela:** as sugestões aparecem em seções por campanha (a de origem; sem origem, a de destino), com o nome da
  campanha em destaque e o orçamento e ROAS Objetivo antes → depois no cabeçalho; seções ordenadas por valor em jogo.
  **Periodicidade:** a análise é recalculada ao abrir a aba, com os dados de Ads lidos a cada 30 minutos (ontem e hoje) e
  completos a cada 3 horas; as mudanças de estrutura seguem a rodada semanal (data em `round.next_round_on`).

## Dados e atualização
- **Leilão por campanha** (`ml_ad_campaigns.auction`, lido no detalhe de cada campanha a cada sync completa): impression
  share, perdas por orçamento e por classificação, `acos_benchmark`, custo e receita, nas janelas `7d` (últimos 7 dias
  fechados), `7d_prev` (os 7 anteriores) e `30d`; `consistent` confere que os três shares somam 1. Só esse endpoint traz
  essas métricas (em `ads/search` dá 400).
- **Anúncios:** `family_id`/`family_name` (produto do ML), `image_quality` e `domain_id`, que a API devolve sem documentar.
  A unidade da análise de Ads é a família, não o anúncio.
- Fonte: API de publicidade do Mercado Livre (`/advertising/...`, somente leitura, `api-version` 1 e 2). A conta de
  anunciante vem de `/advertising/advertisers?product_id=PADS`.
- `Ml::Sync::Ads` lê campanhas (`campaigns/search`), a série diária de cada campanha (`ads/search` com
  `aggregation_type=DAILY` filtrado por campanha) e os anúncios em campanha com as métricas de 7, 30 e 90 dias. Leva
  cerca de 15 segundos e cerca de 25 chamadas.
- Leitura completa **a cada 3 horas** dentro da sincronização normal (`ml_accounts.ads_synced_at`); entre elas, uma
  leitura rápida de ontem e hoje a cada 30 minutos (`ads_recent_synced_at`, `Ml::Sync::Ads.refresh_recent`). Para
  administradores também há o botão "Atualizar do Mercado Livre agora" (`POST /api/ads/sync`, `Ml::AdsSyncJob`).
- Tabelas: `ml_ad_campaigns`, `ml_ad_items` (métricas por janela em `metrics`) e `ml_ad_daily_metrics`.
- **Gasto por anúncio e por dia** (`ml_ad_item_dailies`, usado no custo de Ads de cada venda): lido dia a dia com
  `ads/search` (de = até = o dia). Cada leitura relê os últimos 3 dias e baixa até 8 dias antigos que faltam;
  `ml_ad_day_syncs` guarda quando cada dia foi lido (dia lido depois de acabar = fechado). O botão de atualizar baixa
  todos os dias que faltam de uma vez (cerca de 3 segundos por dia). Dia lido logo depois de fechar cuja soma por
  anúncio não bate com o gasto das campanhas é relido uma vez (2 por rodada, `mismatched_item_days`); diferença que
  continua é do próprio ML e entra como "Ads sem venda" em Vendas, para o total das duas seções bater.
- Anúncio que sai das campanhas é removido na leitura seguinte; anúncio cuja campanha não aparece mais mostra "Campanha encerrada".

## Arquivos
**Front (`lunna-web`)**
- `app/pages/ads.vue`, `app/components/ads/` (`AdsSummary`, `CampaignsTable`, `AdsItemsTable`, `AdsWeeklyEvolution`)
- `app/composables/useAds.ts`, `app/lib/adsClient.ts`, `app/types/ads.ts`

**API (`lunna-api`)**
- `app/controllers/ads_controller.rb` (`GET /api/ads`, `GET /api/ads/items`, `GET /api/ads/campaigns/:id/weekly`, `POST /api/ads/sync`)
- `app/services/painel/ads_query.rb`; `app/services/painel/ads_weekly.rb`; `app/services/ml/sync/ads.rb`; `app/jobs/ml/ads_sync_job.rb`; métodos `ads_*` em `app/services/ml/client.rb`
- Modelos `ml_ad_campaign`, `ml_ad_item`, `ml_ad_daily_metric`; migration `20261018100001_create_ml_ads.rb`

## Pendências
- Só leitura: o Lunna não altera campanhas, orçamentos nem metas no Mercado Livre.
- Não cruza o investimento com o lucro antes Ads do anúncio (margem depois de Ads) nem mostra Brand Ads/Display.
- A coluna de desempenho por palavra-chave não existe na API de Product Ads.

- Períodos: Hoje, Ontem, 7 dias, Mês até hoje (`mtd`, do dia 1º até hoje), 30 dias, 60 dias, 3 meses ou datas escolhidas. Ao entrar na seção, o período começa em **Hoje** (pedido do usuário em 04/11/2026).

## Atualizações de 08–09/11/2026

- Cada sugestão da Análise mostra o anúncio e **todos os SKUs completos** (`Painel::ItemSkus`; nunca abreviar).
- Cards em linguagem simples (`Painel::AdsExplain`): "O que está acontecendo" (com os números em R$) e "O que fazer, passo
  a passo"; termos técnicos em "Detalhes técnicos".
- **Variações:** o ML não pausa a publicidade de uma variação, só do anúncio pai inteiro (família com vários user
  products). Sugestões de pausa listam todas as variações e dizem "anúncio inteiro"; "concentrar verba" só entre anúncios
  separados do mesmo user product (ex.: catálogo e tradicional). Regra do usuário.

## ROAS Objetivo do vendedor (10/11/2026)

Configurações › Ads, por conta do ML (`ml_accounts.ads_roas_target_enabled` / `ads_roas_target`, `PATCH /api/ml_accounts/:id`,
admin). Ligado: a Análise cria o sinal `abaixo_do_roas_objetivo` (família lucrativa, mas com ROAS abaixo do alvo; valor =
gasto − receita ÷ alvo; ação: subir o ROAS Objetivo da campanha para o alvo), não sugere baixar o ROAS Objetivo de campanha
abaixo dele (`campaign_rank_entry`) e as campanhas novas da Estrutura partem dele (`AdsStructure#roas_path`). `rules.roas_goal`.
- **Estratégia até o alvo (11/11/2026):** `AdsAnalysis#goal_plan` — degraus de até 25% por semana no ROAS Objetivo
  (partindo do maior entre o atual e o praticado), alavancas de conversão do anúncio (ficha, qualidade, fotos, clip, capa,
  CTR) em paralelo, trava de vendas (−30% → volta um degrau e segura 2 semanas), aviso de campanha compartilhada. Campanha já
  no alvo: vira acompanhamento (sem valor em jogo) com a trava.

## Atualizações de 10–11/11/2026

- **ROAS Objetivo da conta** (Configurações › Ads, `ml_accounts.ads_roas_target_enabled`/`ads_roas_target`): sinal
  `abaixo_do_roas_objetivo`; nunca sugerir ROAS objetivo abaixo do alvo; a Estrutura usa o alvo como piso.
- **Plano em degraus** (`goal_plan`): subir até 25% por semana, alavancas de conversão, trava se as vendas totais caírem
  30% (volta um degrau e segura 2 semanas), aviso de campanha compartilhada; já no alvo, só acompanhamento.
- **"hoje na campanha X"** (`campaigns_now`): em que campanha os anúncios da decisão estão hoje.
- **Histórico de Ações** (ver "Decisões" acima): Ignorar = 15 dias fora da Análise; Feito = revisão no 8º dia com
  evolução, Aguardar mais 7 dias, Arquivar e novas sugestões.
- **Explicações "?"** (`components/ui/HelpTip.vue`) em Próxima rodada (fila de espera do "O que mexer agora", sem data
  marcada), Observar (sinais sem valor estimável) e Intocáveis (em maturação: anúncios com menos de 30 dias; amostra
  insuficiente: menos de 30 cliques e 500 impressões em 7 dias).

- **Degraus a partir do objetivo da campanha** (13/11/2026): o plano conta os degraus de até 25% a partir do ROAS Objetivo
  configurado na campanha (é o que o ML usa nos lances), não do ROAS praticado. Antes, objetivo 16 com ROAS da semana
  21,6 dava "de 16 para 25" (salto de 56%). O texto "não pule direto" só aparece quando há mais de um degrau.
