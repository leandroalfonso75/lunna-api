# Vendas

Todas as vendas (pedidos) do Mercado Livre dos últimos **3 meses**, com tudo o que a API entrega e o lucro antes Ads de cada uma.

## O que mostra
- **Período:** Hoje (padrão ao abrir), Ontem, 7 dias, 30 dias, 60 dias, 3 meses, **Mês** (lista com o mês atual
  primeiro, "até hoje", e os anteriores em ordem decrescente: 11/2026, 10/2026...; o mais antigo, cortado no limite de 92
  dias, aparece como "parcial"; `?month=2026-10` mostra do dia 1º ao último dia) ou datas escolhidas (no máximo 92 dias
  para trás). O botão "Mês até hoje" saiu em 03/11/2026: é o mês atual da lista (`mtd` continua aceito pela API).
- **Resumo:** vendas, faturamento (e ticket médio), lucro antes Ads (e % do faturamento), tarifas + frete, imposto + despesas
  fixas e custo dos produtos. Vendas canceladas ficam fora dos totais (só aparecem contadas).
- **Contagem de vendas:** uma venda = um carrinho do Mercado Livre (`pack_id`) quando houver, senão o pedido. Carrinho
  com dois produtos são dois pedidos no ML e uma venda no Olist e na tela de vendas do ML; o Lunna conta igual nos
  totais, no ticket médio, nas barras por dia, no gráfico da Visão geral e no card "Hoje". A lista segue por pedido;
  pedidos do mesmo carrinho ganham o selo "Mesmo pedido · 1/2" (balão com o carrinho e os outros pedidos) e um filete
  azul à esquerda (`cart` em cada linha de `GET /api/sales`, calculado sem filtros nem página). Decisão do usuário em
  01/11/2026.
- **Gráfico:** faturamento por dia, com vendas e lucro no balão.
- **Abas por situação** (desde 28/12/2026, como em Pedidos de Venda do Olist): Todos, Em aberto, Aprovado,
  Faturado/Declarado, Preparando envio, Enviado, Entregue e Canceladas, com contagens. Regra em "Abas por situação e DC-e (28/12/2026)".
  Saíram o filtro "Venda: Todas/Pagas/Canceladas" e as guias antigas de envio (a API ainda aceita `status` e `shipping`).
- **Filtros:** logística (Full, Flex, Coleta, Agência, outras), com contagens, e **busca** por nº da venda, produto, SKU,
  anúncio, comprador ou rastreio.
- **Coluna Envio:** situação do envio e, abaixo, o oval do logotipo do Mercado Livre (origem da venda) seguido do selo da
  forma de envio: imagem para Full e Agência (`public/logistica/` no lunna-web-radar: `ml-oval.png`, `full.png` com
  fundo transparente, `agencia.png`); Flex, Coleta e as demais ficam em texto. Pedido do usuário em 02/11/2026.
- **Tabela:** data, produto (foto, título, nº da venda e, na linha de baixo, SKU e unidades), **Cliente** (nome, CPF/CNPJ
  e cidade/UF, uma informação por linha; "Carregando…" até o faturamento ser lido), valor, tarifa, frete, custo, lucro antes Ads (% em cima, R$ embaixo) e envio.
  Colunas de valores: valor, tarifa, frete, imposto, despesas operacionais, custo, **lucro antes Ads**, **Custo Ads** e **Lucro pós
  Ads** (% em cima, R$ embaixo). Resumo com os cartões "Custo com Ads" e "Lucro pós Ads". Ordena por data, valor e % de lucro. Sem barra de rolagem horizontal (tarifa, frete e custo somem em tela estreita).
- **Detalhe (clique na linha):** resultado da venda linha a linha, produtos (variação, tarifa, tipo de anúncio),
  pagamento (forma, parcelas, cupom, reembolso) e envio (situação, logística, destino cidade/UF, rastreio, frete pago pelo
  vendedor e pelo comprador, datas de cada etapa), com link para a venda no Mercado Livre.

## Conta do lucro antes Ads da venda
`receita dos itens − custo − tarifa de venda − frete pago pelo vendedor − despesas operacionais − imposto`
- **Custo:** soma, por item, do custo do SKU × quantidade (`Olist::UnitCost`: PEPS → cadastro → médio; kit = componentes;
  senão o custo manual `ml_costs`). Sem custo em algum item, o lucro da venda não é calculado e ela é contada em
  "vendas sem custo".
- **Tarifa:** `sale_fee` de cada linha do pedido × quantidade (já inclui taxa fixa).
- **Frete do vendedor:** `senders[0].cost` de `/shipments/{id}/costs`. Enquanto o envio não foi lido, vale 0 e a tela avisa.
  **Carrinho:** vendas do mesmo carrinho (pack) viajam no mesmo envio, e o ML informa o frete do envio inteiro em cada
  uma. O Lunna divide esse frete entre as vendas do envio, proporcional às unidades de cada uma (vendas canceladas
  ficam de fora), para não contar o mesmo frete duas vezes. O detalhe mostra o frete do envio, a parte da venda e as
  outras vendas do carrinho.
- **Despesas Operacionais e imposto:** `companies.fixed_expenses_pct` e `tax_pct` × receita.
Implementado em `Painel::SalesQuery#economics`.

## Custo de Ads e lucro pós Ads
- **Custo Ads da venda:** o gasto de publicidade do anúncio **no período escolhido** (seção Ads, `ml_ad_item_dailies`)
  dividido entre as unidades vendidas desse anúncio no mesmo período (vendas não canceladas, sem os filtros da tela),
  vezes as unidades da venda. Assim o gasto de dias sem venda (que costuma virar venda indireta) também entra. Anúncio
  fora de Ads mostra "—" e o lucro pós Ads é o próprio lucro.
- **Ads sem venda:** o gasto de anúncios que não venderam nenhuma unidade no período, mais a diferença entre o gasto
  das campanhas e a soma por anúncio quando o ML não detalha tudo. Não vai para venda nenhuma: aparece no cartão
  "Custo com Ads" e sai do lucro pós Ads do resumo. Com isso o Custo com Ads de Vendas é igual ao total da seção Ads
  no mesmo período. Com filtro ou busca na tela, ele fica de fora (o resumo mostra só o rateado nas vendas filtradas).
- **Pendente:** o dia da venda ainda não foi lido depois de acabar (hoje, por exemplo). O valor é refeito a cada leitura de
  Ads (a cada 30 minutos os últimos 3 dias são relidos) até o dia fechar; o resumo conta as vendas pendentes.
- O detalhe da venda usa o mesmo período da lista e mostra a conta: gasto do anúncio no período ÷ unidades vendidas no
  período.
- Dia lido logo depois de fechar cuja soma por anúncio não bate com o gasto das campanhas é relido uma vez
  (`Ml::Sync::Ads.mismatched_item_days`).

## Cancelamento, reclamação e devolução
- **Motivo na lista e no detalhe:** venda cancelada mostra o tipo de cancelamento (`cancel_detail` do pedido: comprador
  cancelou antes do envio, cancelada por reclamação, envio não entregue, sem estoque, fraude…) e quem pediu. Reclamações
  (`payload.mediations`) são lidas em `/post-purchase/v1/claims/{id}` com o motivo em texto
  (`/claims/reasons/{id}`, ex.: "Me arrependi da compra"), o resultado (a favor de quem, com cobertura do ML) e a
  devolução (`/post-purchase/v2/claims/{id}/returns`: status e dinheiro retido/reembolsado). Ficam em `ml_orders.claims`
  (`Ml::Sync::Claims`, 40 por rodada) e em texto em `Painel::SaleIssues`. Vale também para venda paga com reclamação.
- **Releitura:** além dos pedidos criados nos últimos 4 dias, cada rodada busca os pedidos **alterados** nos últimos 2 dias
  (`order.date_last_updated.from`), para pegar cancelamento e devolução de vendas antigas. Envio é relido sempre que o
  pedido muda depois da última leitura do envio (mesmo já entregue/cancelado). Reclamação é relida quando o pedido muda
  ou a cada 2 horas enquanto estiver aberta.

## Dados e atualização
- Fonte: API do Mercado Livre, somente leitura. Pedido completo em `ml_orders.payload`; linhas em `ml_order_items`
  (com título, SKU, tipo de anúncio e variação); envio em `ml_orders.shipment`; reclamações em `ml_orders.claims`.
- **Privacidade:** do comprador guardamos id, apelido e, desde 03/11/2026 (pedido do usuário, coluna "Cliente"), nome,
  tipo e número do documento (CPF/CNPJ) e cidade/UF, lidos de `/orders/{id}/billing_info` (`Ml::Sync::BillingInfo`,
  150 pedidos por rodada, mais novos primeiro; colunas `ml_orders.buyer_*` e `billing_synced_at`). Rua, número,
  bairro, CEP e telefone continuam fora; o envio segue salvo sem nome, telefone e endereço. Na tela, CPF inteiro só
  para administrador ou usuário com a permissão "Ver CPF/CNPJ completo" (Configurações › Usuários, desde 08/12/2026; os
  demais veem `***.456.789-**`); CNPJ aparece inteiro. São dados pessoais (LGPD): usar só para a
  operação das vendas.
- A sincronização normal (5 min) relê os pedidos criados nos últimos 4 dias e os alterados nos últimos 2 dias, busca o
  envio de 60 pedidos por rodada (`Ml::Sync::Shipments`; envio em andamento é relido depois de 2 h; envio já
  entregue/cancelado só é relido se o pedido mudar depois) e as reclamações de 40 (`Ml::Sync::Claims`).
- A primeira carga de uma conta nova busca 95 dias de pedidos. O botão "Baixar os 3 meses de novo" (administrador,
  `POST /api/sales/sync`) roda `Ml::SalesBackfillJob`, que baixa os pedidos e os envios em pedaços de 100 até acabar
  (cerca de 2 envios por segundo).
- Limite do ML: a busca de pedidos pagina até 10 mil por janela; se uma conta passar disso, quebrar em janelas.

## Arquivos
**Front (`lunna-web`)**
- `app/pages/vendas.vue`, `app/components/vendas/` (`SalesSummary`, `SaleDetailPanel`)
- `app/composables/useSales.ts`, `app/lib/salesClient.ts`, `app/types/sales.ts`

**API (`lunna-api`)**
- `app/controllers/sales_controller.rb` (`GET /api/sales`, `GET /api/sales/:id`, `POST /api/sales/sync`)
- `app/services/painel/sales_query.rb` (filtros, ordenação, totais, lucro, custo de Ads), `sale_issues.rb` (motivo do
  cancelamento/reclamação/devolução em texto)
- `app/services/ml/sync/orders.rb`, `shipments.rb`, `claims.rb`, `sale_fee_rebates.rb`; `app/jobs/ml/sales_backfill_job.rb`, `sale_fee_rebates_backfill_job.rb`, `dce_emission_job.rb`; etiquetas em `app/services/ml/shipping_labels.rb`, `label_splitter.rb` (tirar a DACE) e `app/controllers/shipping_labels_controller.rb`; DC-e em `app/services/ml/dce.rb`, `app/models/ml_dce_emission.rb`, `app/controllers/content_declarations_controller.rb`; cliente em `app/services/ml/client.rb`
- Migrations `20261017200001_add_sale_details_to_ml_orders.rb`, `20261027010001_add_claims_to_ml_orders.rb`

## Pendências
- A comissão e a tarifa fixa aparecem somadas (`sale_fee`); separar exigiria `/orders/{id}` + `/payments`.
- Venda com reembolso parcial (`partially_refunded`) ainda conta a receita inteira.
- Sem exportação para planilha.
- Despesas Operacionais (3%) ainda sem campo de edição em Configurações.
- Vendas sem SKU no anúncio do Mercado Livre ficam sem custo; preencher o SKU no anúncio resolve.
- Custo Ads é um rateio pelo período: o Mercado Livre não informa qual venda veio de qual clique.
- Formato (30/10): valores em R$; sob cada custo (tarifa, frete, imposto, despesas operacionais, custo Ads) o % sobre a receita da
  venda (R$ em vermelho, % em preto); lucro antes Ads e lucro pós Ads com R$ em cima e % embaixo.

## Frete cobrado x previsto (06/11/2026)
O frete da venda é o de `/shipments/{id}/costs` (custo líquido do vendedor). O extrato de faturamento do ML cobra a
**etiqueta cheia** quando o comprador paga parte do frete (venda sem frete grátis); a parte do comprador vem no
pagamento da venda, então cobrado = previsto + parte do comprador (conferido em 217 de 217 envios em 60 dias). O valor
cobrado fica em `shipping.seller_cost_billed`, só para conferência (Financeiro › conciliação); o custo não muda.

## Atualizações de 06–08/11/2026

- **Cupom do vendedor é custo da venda** (regra do usuário): a parte do vendedor no cupom (`coupon_fee` do pagamento do
  Mercado Pago, `mp_payments.coupon_amount`) entra no lucro de toda venda (`SalesQuery#coupons`; `economics.coupon_cost`) e o
  desconto total dado ao comprador fica em `economics.coupon_discount`. Coluna **Cupom** na lista, linha no detalhe e no
  card "Tarifas, frete e cupom".
- **Histórico:** vendas importadas desde 05/2026; filtros de mês/datas vão até a venda mais antiga guardada (máx. 400 dias,
  `SalesQuery#data_start`), não mais só 92 dias.
- **Tarifa diferenciada:** em promoção SMART (co-participação), o ML devolve a parte dele no desconto como redução da
  comissão; a tarifa da venda é a cobrada de fato (bate com `ml_sale_fee` do pagamento).

## Custo Ads por venda: regra confirmada (11/11/2026)

- O usuário revisou e manteve o rateio: gasto do anúncio no período ÷ todas as unidades vendidas dele no período (com e
  sem Ads). Não usar o ACOS da campanha por venda nem dividir só pelas vendas atribuídas a Ads: os dois somam mais que o
  gasto real (o ML não diz qual pedido veio do anúncio pago). Dia não fechado deixa a venda "pendente".

## Despesas Operacionais por mês (11/11/2026)

- O percentual de despesas operacionais da venda é o do **mês da venda**: lançado em Financeiro › Despesas › Incluir Despesas
  (mês fechado) ou o padrão da empresa (`economics.fixed_expenses_pct`). Ver `docs/secoes/financeiro.md`.

## Forma de envio como figura em todo o Lunna (14/11/2026)

- Componente `components/ui/LogisticBadge.vue` (front): Full e Agência pelas imagens de `public/logistica/`, Flex por
  `flex.svg` (letras azuis #3483FA). Usado em Vendas (coluna Envio e detalhe), Reclamações (lista, A atender, Devoluções,
  Contestar), Anúncios, Curva ABC e Financeiro (Por logística). Coleta e outras formas seguem em texto.

## Rebate, Margem de Contribuição e Lucro Líquido (27/12/2026)

Pedido do dono: mostrar o quanto o rebate do Mercado Livre rende e a margem de contribuição, e destacar o lucro líquido.
- **Rebate da tarifa:** em ofertas com parte do ML ("funding_mode sale_fee" em `/orders/{id}/discounts`), o ML desconta a
  parte dele da comissão. A tarifa da venda (`ml_order_items.sale_fee`) já vem líquida e continua sendo a usada no lucro.
  A tarifa cheia e o rebate do pedido vêm de `GET /billing/integration/group/ML/order/details?order_ids=...`
  (`sale_fee.gross`, `net`, `rebate`; até 50 pedidos por chamada) e ficam em `ml_orders.sale_fee_gross`,
  `sale_fee_rebate` e `fee_rebate_synced_at` (`Ml::Sync::SaleFeeRebates`). Exemplo: venda de R$ 185,14 com tarifa cheia
  de 12% (22,22) cobrada a 8,5% (15,81): rebate de 6,41.
  - A sincronização normal lê um lote de 50 por rodada (mais novas primeiro). Pedido que o faturamento ainda não traz é
    tentado de novo depois de 2 h; passados 10 dias da venda, fica com rebate 0.
  - Vendas já importadas: `Ml::SaleFeeRebatesBackfillJob.perform_later(conta_id)` (ou com `since: "2026-12-01"`), em
    lotes com pausa de 15 s. O faturamento aceita poucas chamadas por minuto e devolve o 429 como 400
    ("...[ML_DETAILS_BY_ORDER][429]"): o backfill espera 60 s e tenta o mesmo lote de novo.
    O token do ML é renovado antes de cada lote (uma rodada pode passar do que resta do token: em 27/12/2026 a carga
    parou com "token inválido"). Se o ML recusar o token (401), o job marca o token como vencido e se reagenda em 1 min
    para renovar, até 3 vezes seguidas.
  - Card **Ganhos com Rebate**: soma do rebate das vendas não canceladas no período/filtro (`summary.fee_rebate`), com
    "Desconto na tarifa do ML em N vendas" e, se faltar leitura, "x ainda sem leitura" (`orders_without_rebate`).
    Cada venda traz `economics.fee_rebate` (null = não lido) e `fee_gross`.
- **Margem de Contribuição:** método usual, MC = receita − custos e despesas variáveis; MC% = MC ÷ receita × 100.
  Variáveis: custo dos produtos (PEPS), tarifa líquida, frete do vendedor, cupom do vendedor, imposto e Ads (rateado e,
  sem filtro, o "Ads sem venda", igual ao lucro pós Ads). As despesas operacionais (fixas) não entram. Mesma base do
  lucro: só vendas com custo. É o lucro pós Ads somado de volta às despesas operacionais (`economics.contribution_margin`,
  `summary.contribution_margin` e `_pct`). O card mostra o % grande, o R$ abaixo e a fórmula em letra pequena.
- **Lucro pós Ads (Lucro Líquido):** novo título do card; o valor fica verde se positivo, vermelho se negativo e na cor
  padrão se zerado (igual na Margem de Contribuição).
- Front: `components/vendas/SalesSummary.vue` (10 cards, 5 por linha em tela larga) e `components/dashboard/KpiTile.vue`
  (props `tone`, `sub` e `note`).

## Abas por situação e DC-e (28/12/2026)

Pedido do dono: abas iguais às de Pedidos de Venda do Olist e, na conta CPF, emitir a DC-e pelo Lunna.

- **Aba = situação de agora no ML** (`Painel::SalesQuery::STAGE_SQL`, `GET /api/sales?stage=`; contagens em `counts.stage`):
  - **Em aberto** (`open`): paga, envio em `pending`/`handling` (inclui `buffered`): o ML ainda não liberou o envio, não sai
    hoje. Mostra "Libera em dd/mm" (`shipping_option.buffering.date`, gravado como `shipment.release_date`).
  - **Aprovado** (`approved`): `ready_to_ship` + `invoice_pending`: liberada para postar, falta a NF-e (conta CNPJ) ou a
    DC-e (conta CPF). Passada a data limite de postagem (`GET /shipments/{id}/sla` → `expected_date`, gravado como
    `shipment.post_deadline`), aparece **Atrasada**.
  - **Faturado/Declarado** (`invoiced`): NF-e ou DC-e emitida, etiqueta ainda não gerada (`ready_to_ship` +
    `ready_to_print`). Aqui fica o botão **Gerar etiquetas**.
  - **Preparando envio** (`preparing`): etiqueta gerada, ainda não postada (`printed`, `in_packing_list`, `packed`,
    `in_hub`...). **Full** fica aqui até o ML despachar (o vendedor não gera etiqueta), nunca em Em aberto/Aprovado.
    A aba Faturado/Preparando envio foi dividida nessas duas no mesmo dia, a pedido do dono.
  - **Enviado** (`shipped`): "A caminho" no ML (`shipped`); não entregue e devolvida também, com aviso.
  - **Entregue** (`delivered`): entregue ao comprador (`delivered`). Aba pedida pelo dono no mesmo dia, entre Enviado e
    Canceladas.
  - **Canceladas** (`cancelled`): pedido cancelado/inválido ou envio cancelado.
  - Sem envio do ML (a combinar, retirada): paga fica Em aberto; com a tag `delivered`, Entregue. Aguardando pagamento só
    aparece em Todos. Período sem hoje: as abas mostram a situação de agora das vendas do período (atrasadas aparecem).
  - Carrinho: um envio só, então as vendas do carrinho ficam na mesma aba.
- **Atualização:** envio que ainda não saiu (`pending`, `handling`, `ready_to_ship`) de venda dos últimos 20 dias é relido
  a cada rodada (5 min); os demais, de 2 em 2 h. A fila lê primeiro os nunca lidos e depois os lidos há mais tempo.
  Depois de emitir a nota no ERP ou a DC-e, o envio entra na frente da fila (`Ml::Sync::Shipments.refresh_soon!`).
- **Tipo da conta:** `ml_accounts.doc_type` (CPF/CNPJ, de `GET /users/me` → `identification.type`, na rodada de
  sincronização, `Ml::Sync::Profile`). Conta CPF → DC-e; sem leitura, NF-e.
- **DC-e** (`Ml::Dce`, `ml_dce_emissions`, `Ml::DceEmissionJob`), documentação do ML em
  developers.mercadolivre.com.br/pt_br/importar-nota-fiscal (enviada pelo dono):
  - Vale para MLB, vendedor PF ou PJ não contribuinte, logística `drop_off`, `xd_drop_off` ou `cross_docking`. Prazo do ML:
    3 dias corridos; sem DC-e, o ML cancela o pedido (a tela mostra "DC-e vence em…" em Em aberto e Aprovado). A
    documentação diz "da venda", mas em 28/12/2026 havia vendas de 22/12 da MANUORTIZ ativas sem DC-e, liberadas pelo ML
    só em 28/12: o Lunna conta da liberação do envio (`date_ready_to_ship`; antes dela, o dia previsto) e, sem elas, da venda.
  - Emitir: `POST /mlb/order/{order_id}/dce/emission` (sem corpo) → `{ "id": cobertura }`. Situação:
    `GET /mlb/order/{id}/dce/info` → `status` (`COVERED` quando emitida; a documentação diz `completed`), `documents`
    (DC-e e CT-e, com `dce_key`, `status` authorized/rejected e `files`). Sem DC-e: 404 `{"coverages":[]}`. Arquivo:
    `GET /mlb/order/{id}/dce/info/{dce_key}?doctype=pdf|xml|json`.
  - **Uma DC-e por envio:** os pedidos do mesmo carrinho trazem a mesma (conferido em 28/12/2026, MANUORTIZ, carrinho
    2000016842902123). O Lunna emite pelo primeiro pedido do envio e guarda todos em `order_ids`.
  - Botão **Emitir DC-e** (barra das vendas marcadas, conta CPF): só ativo se todas as marcadas estiverem aptas
    (`stage.dce_ready`, a mesma regra do servidor em `Ml::Dce.block_reason`); senão fica desativado com o motivo. Janela:
    confirmação (documento fiscal, não tem volta), emissão em segundo plano e o resultado de cada envio, com PDF e XML da
    DC-e e do CT-e (`GET /api/sales/content_declarations/:id/file`). Na lista, cada venda mostra "DC-e emitida" e os arquivos.
  - Proteções: qualquer venda não apta recusa o pedido todo (422 com o motivo de cada uma); índice único por envio com
    emissão em andamento ou emitida; antes do POST, `GET /dce/info` (DC-e emitida no site do ML só é registrada);
    `requested_at` gravado antes do POST, para o job nunca emitir duas vezes. O job consulta a cada 20 s, até 10 min.
    `LUNNA_ML_DCE_WRITES=off` desliga a emissão no ambiente. A habilitação no ML é em ondas: vendedor PF ainda não
    habilitado recebe o erro do ML na emissão.
  - Rotas: `POST /api/sales/content_declarations` (order_ids[]), `GET /api/sales/content_declarations?order_ids[]=`
    (situação), `GET /api/sales/content_declarations/:id/file?key=&doctype=`.
- **Etiquetas** (`Ml::ShippingLabels`, botão **Gerar etiquetas** na barra das vendas marcadas):
  - `GET /shipment_labels?shipment_ids=1,2&response_type=pdf|zpl2`, até 50 envios por chamada, num arquivo só (PDF; ZPL
    para impressora Zebra vem num .zip). Não cria documento fiscal, mas o ML passa o envio para `printed`: a venda vai
    para Preparando envio. Uma etiqueta por envio (as vendas do carrinho dividem a mesma). Uma conta por vez.
  - Botão só ativo se todas as marcadas tiverem etiqueta a gerar (`stage.label_state`: `ready` em `ready_to_print`,
    `reprint` em `printed`, com aviso de reimpressão). Antes de gerar, o Lunna relê cada envio no ML
    (`GET /shipments/{id}`) e recusa tudo se alguma não puder (motivo de cada venda: falta NF-e/DC-e, Full, já enviada...).
  - O formato escolhido (PDF ou ZPL) fica na conta (`ml_accounts.settings["label_format"]`). Depois de gerar, os envios
    entram na frente da fila de releitura. `LUNNA_ML_LABEL_WRITES=off` desliga no ambiente.
  - Rotas: `POST /api/sales/shipping_labels/preview` (order_ids[]) e `POST /api/sales/shipping_labels` (order_ids[],
    label_format, label_content), que devolve o arquivo; o cabeçalho `X-Lunna-Labels` diz o que saiu (`label_only`,
    `no_dce`, `full_fallback` ou `full`).
  - **Somente etiqueta ou etiqueta e DC-e** (29/12/2026, pedido do dono): nas contas com DC-e (`content_declaration?`) o
    ML manda a DACE (declaração auxiliar da DC-e) junto com cada etiqueta, e quase nunca se usa. A janela pergunta
    "Gerar somente etiqueta de envio" (marcada na primeira vez) ou "Gerar etiqueta e DC-e"; a escolha fica na conta
    (`settings["label_content"]`: `label` | `label_dce`). Contas CNPJ contribuinte não têm a escolha (lá o arquivo só traz
    a etiqueta) e o arquivo sai como vem do ML. Não há parâmetro do ML para vir só a etiqueta: quem separa é o Lunna
    (`Ml::LabelSplitter`), sem mexer nas etiquetas:
    - ZPL (.zip com `Etiqueta de envio.txt` e `Controle.pdf`): blocos `^XA...^XZ` alternando etiqueta (Code 128 do nº do
      envio, `^FD>:<envio>`) e DACE ("DACE RESUMIDA", "Chave de Acesso DC-e", `chDCe=`). Saem os blocos da DACE e o
      `Controle.pdf` (lista de separação); os blocos de etiqueta ficam byte a byte iguais.
    - PDF: A4 paisagem com painéis de ~256 x 422 pt lado a lado (etiqueta, DACE, etiqueta...) e, no fim, a lista de
      separação em A4 retrato. Cada painel é achado pela borda e reconhecido pelo texto; cada etiqueta vira um Form XObject
      (vetor, recortado pela borda, escala 100%) e as etiquetas são remontadas em A4 paisagem, uma por coluna (até 3 por
      página), no mesmo lugar vertical. A DACE e a lista de separação saem. O Lunna relê o PDF montado e confere a borda
      de cada etiqueta.
    - Segurança: cada envio pedido precisa ter exatamente uma etiqueta (pelo nº do envio) e nada pode ficar sem
      reconhecer (bloco, página ou texto fora de painel, etiqueta e DACE no mesmo painel, PDF girado). Senão o arquivo
      vem completo, como veio do ML, e a janela avisa.
    - Conferido em 29/12/2026 com arquivos reais da MANUORTIZ: ZPL de 9 envios (DACE identificada em todos) e PDF/ZPL de
      1 envio (etiqueta idêntica pixel a pixel, códigos de barras e QR lidos iguais). PDF com vários envios só com
      arquivos fictícios: confira na primeira impressão com várias vendas.
  - Pendência: a documentação pede assinar o tópico `shipments` nas notificações do ML; o Lunna não usa notificações e
    relê os envios ativos a cada 5 min.

## Nota fiscal no ERP: uma por carrinho (28/12/2026)

Botão **Emitir nota fiscal no ERP** (desde 17/12/2026, `Olist::SaleInvoice`, `erp_invoices`, `POST /api/sales/erp_invoices`
e `/preview`): para as vendas marcadas, o Lunna cria um pedido no ERP (marcador "Saída <conta>"), gera a nota, manda
autorizar e passa o pedido para "Enviado".
- **Carrinho** (pedido do dono em 28/12/2026): o ML exige uma nota por envio com todos os itens, e as vendas do mesmo
  carrinho (`pack_id`) viajam juntas. Marcar uma venda do carrinho já leva as outras (mesma conta, não canceladas): um
  pedido e uma nota no ERP com todos os produtos e o valor somado (`numeroOrdemCompra` = carrinho; observação
  "venda <conta> carrinho <pack> (vendas a, b)"). A conferência mostra "Carrinho com N vendas: será emitida 1 nota com
  M produtos". A nota fica em todas as vendas (`erp_invoices.order_ids`; `order_id` = a de menor número) e nenhuma
  outra é emitida para o carrinho, nem quando uma nota antiga (de antes da regra) cobre só uma das vendas: a tela avisa
  em qual venda ela está.
- Cada linha da nota tem `key` = venda + anúncio (o carrinho pode ter o mesmo anúncio em duas vendas, ex.: duas cores);
  no modo "outro valor", `values[venda principal][key]`.
- Antes da regra, em produção, dois carrinhos da MANUORTIZ ficaram com nota de um produto só: carrinho 2000016782729553
  (NF 3411, venda 2000020355889936, 22/12; a venda 2000020355895492 ficou sem nota) e carrinho 2000016781723903
  (NF 3412, venda 2000020354816042, 22/12; as vendas 2000020354807270 e 2000020354814126 ficaram sem nota).
- A DC-e segue a mesma ideia: uma por envio (ver acima); a janela avisa que as vendas do carrinho vão juntas.

## Seleção de vendas na barra de ações (28/12/2026)

A venda pode ser marcada se servir para pelo menos uma ação da barra (Emitir nota fiscal no ERP, Emitir DC-e, Gerar
etiquetas); cada botão é que libera ou não conforme as marcadas, com o motivo (`lunna-web/app/lib/salesSelection.ts`).
Antes, a venda com nota emitida no ERP não podia ser marcada (regra de quando só havia a nota): em 28/12/2026 a venda
2000020450122648 da MANUORTIZ, com DC-e e depois nota no ERP, ficou sem poder Gerar etiquetas. A nota no ERP fica
desativada só quando todas as marcadas já têm nota; senão avisa quais ficam de fora.

## Tempo para a venda mudar de aba depois da DC-e (28/12/2026)

Medido na primeira DC-e (venda 2000020414357586): POST às 13:33:50; o ML passou o envio para
`waiting_for_carrier_authorization` às 13:33:59 e para `ready_to_print` às 13:34:00 (~10 s do ML: DC-e e CT-e). O Lunna
só via a DC-e na consulta de 20 s, relia o envio na rodada seguinte (até 5 min, worker de 1 thread) e a tela só se
atualizava de 60 em 60 s. Desde então:
- `Ml::DceEmissionJob` consulta o `/dce/info` a cada 5 s (até 10 min) e roda na frente da sincronização (prioridade -10).
- Confirmada a DC-e, `Ml::ShipmentRefreshJob` relê o envio já e de novo a cada 5 s (até ~2 min) enquanto ele estiver em
  `invoice_pending`/`waiting_for_carrier_authorization`; o mesmo depois de gerar etiquetas (até sair de `ready_to_print`)
  e uma leitura na hora depois da nota no ERP.
- DC-e confirmada com o envio ainda em `invoice_pending`: a venda já aparece em **Faturado/Declarado** com "Aguardando o
  ML liberar a etiqueta" (`stage.waiting_ml`); Gerar etiquetas fica bloqueado até o ML liberar.
- A janela da DC-e avisa a tela a cada emissão concluída e a lista se atualiza na hora, e de novo em 8 s e 20 s.

## Perfil fiscal, NF-e + DC-e e documento faltante (28/12/2026)

Pedidos do dono no mesmo dia:
- **DC-e só para Pessoa Física e PJ não contribuinte** (developers.mercadolivre.com.br/pt_br/integracao-dce). O ML não
  informa se a PJ é contribuinte (conferido com GET em `/users/me`: só `identification.type` e `company.state_tax_id`, a
  Inscrição Estadual; não há campo de contribuinte, e as rotas de dados fiscais não aceitam GET). Por isso
  `ml_accounts.fiscal_profile` (pf, pj_nao_contribuinte, pj_contribuinte; nulo = automático): conta CPF é PF automática;
  CNPJ começa como PJ contribuinte e o administrador troca em **Configurações > Contas > Perfil fiscal**, que mostra se o
  cadastro no ML tem Inscrição Estadual (`state_tax_id_present`, lido na sincronização). `MlAccount#content_declaration?`
  segue o perfil; nas contas sem DC-e não aparece botão, rótulo nem aviso de DC-e (a LUNNA_SHOP, CNPJ com IE, fica sem).
- **Documento faltante:** emitido só um dos documentos (a DC-e pelo Lunna, ou a nota no ERP pelo Lunna), a venda vai para
  Faturado/Declarado mesmo com o envio ainda em `invoice_pending`; ali `stage.waiting_ml` + `waiting_reason` ("Falta a
  DC-e para o ML liberar a etiqueta", "Aguardando o ML liberar a etiqueta") e `stage.docs` ("DC-e ✓ · NF-e pendente" na
  linha). Os botões Emitir nota no ERP e Emitir DC-e continuam valendo ali; a DC-e só enquanto o ML ainda espera o
  documento (`invoice_pending`; liberada a etiqueta, o ML já tem o documento). Erro do ML vira a mensagem da emissão.
- **Botão Emitir NF-e e DC-e** (barra das vendas marcadas, aba Aprovado, conta com DC-e): a janela da nota no ERP com uma
  confirmação só (documentos fiscais, sem volta); depois da nota, a DC-e de cada carrinho com nota (emitida agora ou
  antes) pelo `POST /api/sales/content_declarations`, com os dois resultados separados. Carrinho em que a nota deu erro
  fica sem DC-e. Só libera se todas as marcadas estiverem aptas à DC-e.
