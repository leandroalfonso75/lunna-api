# Anúncios

Tabela de anúncios do Mercado Livre com o **lucro antes Ads por unidade**.

## O que mostra
- Abas por situação (Ativos, Pausados, Finalizados, Todos), busca e filtros por tipo e envio.
- Colunas: Anúncio, SKU, Preço, Estoque, **Custo, Comissão, Frete/taxas, Desp. Oper., Imposto, Lucro antes Ads (% em cima,
  R$ embaixo)**, Cobertura e Qualidade. Cobertura e Qualidade somem abaixo de 1280 px de largura (continuam no detalhe).
- A tabela não tem barra de rolagem horizontal.
- Ao clicar no anúncio abrem cards: Preço e oferta, **Desempenho 7 dias** (visitas, vendas, conversão, variação nas
  vendas, faturado, após tarifa), **Resultado por unidade**, Estoque e cadastro, Qualidade.
- Ordenação por preço, estoque, cobertura, qualidade, título, SKU e **% de lucro antes Ads** (as colunas de custo e
  despesas não ordenam).
- **Vendas** (depois de Estoque): total do ML e os últimos 30 dias; ordena pelo total (clique em "Vendas") ou pelos 30
  dias (clique em "30d"). Ver "Coluna Vendas" abaixo. A aba Catálogo continua com a sua coluna "Vendas 30d".

## Coluna Vendas (29/12/2026, pedido do dono; a mesma em Anúncios e na Curva ABC)
- Unidades vendidas, total em destaque e "30d: N" embaixo; regra única na API (`Painel::SalesColumn`, campos
  `sales_total` e `sales_30d`), e a mesma dica (`lunna-web/app/lib/salesColumn.ts`).
- **Total**: `ml_items.sold_quantity`, o total do Mercado Livre desde a criação do anúncio (os pedidos importados só
  começam em dez/2025). Conferido com a API do ML em 29/12/2026: é o número exato para o dono do anúncio (não por faixa),
  conta unidades (não pedidos), soma as variações do anúncio e inclui parte das canceladas (MLB4954103843: 503 = 473
  pagas + 29 canceladas + 1 reembolso parcial; MLB5344110015: 118, com 115 pagas e 8 canceladas). Cada anúncio tem o
  seu: catálogo e tradicional do mesmo produto contam separado. Sem leitura do ML aparece "—".
- **30d**: `item_metrics.units_30d`, unidades dos pedidos pagos dos últimos 30 dias completos (até ontem, fuso de São
  Paulo). Não depende de filtro da tela.
- Os dois números são unidades; o total do ML pode ser um pouco maior que os pedidos pagos por contar canceladas.

## Conta do lucro antes Ads (por unidade vendida)
`preço de venda − custo − comissão − frete/taxas − despesas operacionais − imposto`
- **Custo:** do Olist pelo SKU (`Olist::UnitCost`: PEPS → cadastro → médio → custo da última entrada; kit = soma dos componentes). Sem custo no
  Olist, usa o custo manual do SKU (`ml_costs`: custo + extra). Anúncio com variações cujo SKU do anúncio não existe
  no Olist (ex.: MONDSC13-DIF, variações LS-SC13-DIF-110/220, kits do secador + LS-DIF): custo = média dos SKUs das
  variações vendidas nos últimos 90 dias, ponderada pelas unidades (`Painel::VariationCost`, fonte "variacoes"); vale
  também em Promoções e na Análise de Ads. Sem nenhum, aparece "sem custo" e o lucro não é calculado.
- **Comissão:** parte percentual da tarifa prevista no anúncio (`fee_now` menos taxa fixa e financiamento, lidos de
  `fee_details`). Sem o detalhe, a tarifa inteira entra como comissão.
- **Frete/taxas:** frete pago pelo vendedor (`ship_cost`) + taxa fixa + financiamento.
- **Despesas Operacionais:** % do preço, campo `companies.fixed_expenses_pct` (padrão 3%; ainda sem tela de edição).
- **Imposto:** `companies.tax_pct` (Configurações > Impostos e margem) × preço.
- Lucro em R$ e em % do preço de venda. Implementado em `Painel::ItemEconomics`.

## Arquivos
**Front (`lunna-web`)**
- `app/pages/anuncios.vue`, `app/components/painel/ItemsTable.vue`
- `app/composables/useItemsTable.ts`, `app/lib/itemsQuery.ts`, `app/lib/painelClient.ts`, `app/types/painel.ts`

**API (`lunna-api`)**
- `app/controllers/items_controller.rb` → `GET /api/items`
- `app/services/painel/`: `item_query` (filtro, busca, ordenação, paginação), `item_economics` (lucro), `item_metrics`
  (agregados), `filter_expression`, `labels`, `alerts`
- `app/services/olist/unit_cost.rb`, `kit_resolver.rb` (custo vindo do Olist)
- `app/services/ml/sync/*` (leitura do Mercado Livre; `details.rb` guarda tarifa e frete)

## Regras importantes
- Ordenar por `net_profit_pct` calcula o lucro de todos os anúncios do filtro antes de paginar; anúncios sem lucro vão
  sempre para o fim.
- A tarifa detalhada de cada anúncio é relida a cada 12 h.

## Pendências
- Anúncio sem custo é o de produto sem nenhuma entrada com valor no Olist; preencher o preço de custo no cadastro do produto
  (aba Custos) resolve na próxima leitura.
- Campo "Despesas Operacionais" editável em outra página.

## Custo de Ads e lucro pós Ads (30/10)
- **Custo Ads** por unidade = gasto do anúncio em Product Ads nos últimos N dias fechados ÷ unidades vendidas dele no
  período (vendas não canceladas), com N em Configurações → Anúncios (`companies.ads_cost_days`: 7, 15 ou 30; padrão
  15). Sem gasto, ou gasto sem venda, fica zero. Código em `Painel::AdsUnitCost` (também usado pelas Promoções).
- **Lucro pós Ads** = lucro antes Ads − custo Ads por unidade (`Painel::ItemEconomics`, `net_profit_after_ads`); ordenável.
- Na tabela, os custos (custo, comissão, frete/taxas, despesas operacionais, imposto, custo Ads) mostram o valor em R$ em
  vermelho e, abaixo, o % sobre o preço de venda; os lucros mostram R$ em cima e % embaixo.

## Aba Catálogo (08/11/2026)

`GET /api/items/catalog` (`Painel::CatalogQuery`, `CatalogTable.vue`): todos os anúncios de catálogo com **Sincronizado**
(tem `item_relations` com um tradicional, como em Promoções) ou **Não sincronizado**, **Ganhando / Compartilhando / Perdendo**
(`catalog_status` do price_to_win, lido a cada 30 min só para ativos; pausados ficam "Sem leitura"), preço para ganhar,
preço do vencedor e motivo, SKUs completos, preço e vendas 30d. Cartões do topo filtram; busca por MLB, título ou SKU.

## Aba Tradicional (25/11/2026, pedido do usuário)

- Ao lado de Catálogo. É a mesma tabela da aba Todos (`ItemsTable.vue` com `kind="traditional"`), só com os anúncios que
  **não** são de catálogo: `GET /api/items?kind=traditional` (`Painel::ItemQuery`, `item_metrics.catalog` falso ou vazio).
  Filtros de criação e de vendas, ordenação, seleção, Editar/Excluir e as contagens (Ativos, Pausados, Finalizados,
  Todos) valem igual; as contagens contam só tradicionais.
- Abaixo do título de cada anúncio: **Sincronizado com catálogo** (verde) ou **Não sincronizado com catálogo** (amarelo), e o
  código de cada anúncio de catálogo sincronizado como **link** para o anúncio publicado (abre em outra aba). Na API, cada
  linha traz `catalog_sync`: `[{ item_id, permalink, status }]` (vazio = não sincronizado; `nil` nos de catálogo).
- A regra de sincronização é a de Promoções: `item_relations` de qualquer um dos dois lados (`Painel::CatalogSync`).
  `Painel::PromotionsQuery#synced_with_catalog` passou a usar a mesma classe (conferido em 25/11/2026 na LUNNA_SHOP: 72
  tradicionais sincronizados pelas duas formas, mesmo conjunto).
- **Excluir tradicional sincronizado** (vale nas abas Todos e Tradicional): antes de abrir a confirmação, a tela pergunta à
  API (`GET /api/items/delete_preview?item_ids[]=`) quais selecionados são sincronizados. A janela avisa "O anúncio de
  catálogo também será excluído" com `tradicional → catálogo` e soma os catálogos no total. Com **Sim**, vai
  `with_catalog=true` em `bulk_delete`: para cada tradicional, o(s) catálogo(s) saem **primeiro** e depois o tradicional;
  se o ML recusar o catálogo, o tradicional **não** é excluído (não fica catálogo órfão). A tela mostra o resultado de cada
  anúncio (o catálogo aparece como "catálogo sincronizado a MLB…"). Sem `with_catalog`, a API recusa (422) a exclusão de
  um tradicional sincronizado. Catálogo já finalizado não entra. Catálogo também selecionado sai uma vez só.

## Curva ABC, data de criação, seleção, excluir e editar (24/11/2026, pedido do usuário)

- **Curva**: bola ao lado do anúncio, azul = A, verde = B, vermelha = C. É a mesma curva da seção Curva ABC
  (`Abc::Classifier`, faturamento de 30 dias acumulado com os cortes da empresa). "—" = fora da curva (finalizado sem venda).
- **Criado em**: `ml_items.date_created` (data de criação no ML, DD/MM/AAAA).
- **Ordenação** por curva (`sort=curve`: A→B→C; inverte para C→B→A) e por data de criação (`sort=date_created`: mais novo
  primeiro), feita na API sobre a lista inteira (`Painel::ItemQuery#sorted_by_extra`). Sem valor vai para o fim.
- **Caixa de seleção** à esquerda de cada anúncio, mais "selecionar todos da página" no cabeçalho. Com algum selecionado,
  aparece a barra com **Editar anúncios selecionados** e **Excluir anúncios selecionados**. A seleção vale para a página
  na tela: mudar de página ou de filtro tira da seleção o que saiu da tela.
- **Excluir** (só admin): janela "Confirma a exclusão do(s) anúncio(s) selecionado(s)?" com a lista e o aviso, e os botões
  Sim/Não. Sim chama `POST /api/items/bulk_delete` (`item_ids[]`, `confirm=true`, até 50), que no ML **finaliza**
  (`status=closed`) e depois **marca como excluído** (`deleted=true`), anúncio por anúncio (`Ml::ItemDeletion`). Não tem
  volta: excluído não pode ser reativado, só publicado de novo como anúncio novo. O ML pode recusar (ex.: estoque no Full,
  anúncio em revisão); o recusado não impede os outros, e a tela lista o motivo de cada um. Cada tentativa fica em
  `ml_item_edits` (kind `exclusao`). No Lunna o anúncio excluído passa a "Finalizado".
- **Editar**: só um anúncio, ou vários com o(s) mesmo(s) SKU(s). Os SKUs de cada anúncio são o do anúncio mais os das
  variações; a API confere em `GET /api/items/bulk_edit` (`Painel::BulkEditGroup`, até 20) e explica quando os SKUs não
  batem. O primeiro selecionado é o principal: os editores leem e sugerem a partir dele, e a publicação vale também para os
  outros, que vêm marcados na confirmação e podem ser desmarcados (`also_item_ids[]`).
  - **Ficha técnica**: modo completo (`all=true` em `/api/items/:id/specs`), com os campos já preenchidos (valor atual,
    "alterado" e "desfazer") e os que faltam. "Sugerir características" pela IA. Publica só o que mudou. Atributos de
    variação (cor, voltagem, GTIN) ficam de fora.
  - **Descrição**: o editor da Curva ABC, com "Sugerir descrição".
  - **Imagens**: o gerador com IA da Curva ABC (`AbcPhotoGenerator`). As fotos aprovadas vão para o principal e depois para
    os outros do mesmo SKU (`PicturePublisher` aceita esses destinos).

## Filtro "Anúncios criados há mais de" (24/11/2026, pedido do usuário)

- Acima das abas Todos, Catálogo e Tradicional: 30, 60, 90, 180 ou 365 dias, ou **Personalizado** (campo só de números, até 36.500
  dias). Vale para as duas abas e para as contagens (Ativos, Pausados, Finalizados, Todos e os contadores do Catálogo).
- API: `created_older_than=N` em `GET /api/items` e `GET /api/items/catalog` (`Painel::CreatedFilter`, por
  `ml_items.date_created < agora − N dias`). Vazio, zero ou não numérico = sem filtro. O modo focado (`?id=`) ignora o filtro.

## Filtro "Quantidade de Vendas" (25/11/2026, pedido do usuário)

- Logo abaixo de "Anúncios criados há mais de": Sem vendas, +5, +10, +25, +50, +100, +500, +1.000, +5.000 vendas ou
  **Personalizado** (campo só de números, N vendas ou mais). Cumulativo com o filtro de criação (ex.: criados há mais de
  90 dias **e** sem vendas). Vale para as duas abas e para as contagens.
- Pelo total vendido do anúncio desde a criação, como o Mercado Livre informa (`ml_items.sold_quantity`, relido a cada
  sincronização), não só pelos pedidos importados no Lunna (que cobrem os últimos meses).
- API: `sales=none|N` em `GET /api/items` e `GET /api/items/catalog` (`Painel::SalesFilter`); os dois filtros juntos em
  `Painel::ListingFilters`. "+N" = N ou mais. Front: `ListingFilterSelect.vue`, usado pelos dois filtros.
- Revisto em 25/11/2026 (pedido do usuário): as opções viraram **faixas**: Sem vendas, 1 a 4, 5 a 9, 10 a 24, 25 a 49,
  50 a 99, 100 a 499, 500 a 999, 1.000 a 4.999, 5.000 a 9.999 e Personalizado com **de/até** ("até" vazio = de N para
  cima). API: `sales=none|A-B|A-` (o formato antigo `N` = N ou mais continua aceito; faixa invertida = sem filtro).
- Os dois filtros só valem depois de clicar em **Aplicar** (botão azul arredondado ao lado de cada um; Enter no campo
  personalizado também aplica). Enquanto não aplicar, aparece "clique em Aplicar para filtrar". "Limpar" tira o filtro na hora.

## Filtros pelo anúncio pai, com variações (25/11/2026, pedido do usuário)

- No modelo de User Products do ML cada variação é um anúncio próprio; o pai é a família (`ml_items.family_id`, mesma
  regra de `Ml::ItemVariations`: mesma família, mesmo tipo Clássico/Premium, fora do catálogo). Anúncio de catálogo e
  anúncio sem família são o próprio pai.
- Com "Anúncios criados há mais de" ou "Quantidade de Vendas" aplicado, as abas Todos e Tradicional mostram **só o pai**
  de cada família (`Painel::ListingFamilies`), e o filtro olha a família inteira:
  - **vendas** = soma de todas as variações (1.000 + 100 + 50 + três sem venda = 1.150: não aparece em "Sem vendas";
    3 + 4 = 7: aparece em "5 a 9");
  - **criação** = a data do anúncio mais antigo da família (quando o pai foi criado).
  Motivo: não aparecer como "sem vendas" uma variação cujo pai ainda vende pelas outras. As contagens das abas contam pais.
- O pai é a variação que melhor representa a família (ativa antes de pausada/finalizada, depois a que mais vendeu). A linha
  mostra o selo **"N variações · X vendas"** (vendas somadas) e a data de criação do pai; a seta abre a lista das variações
  (como em Produtos). API: `family: { count, sold_total, date_created, item_ids }` em cada linha e `grouped_by_parent: true`.
- **Excluir o pai exclui todas as variações**: com os filtros aplicados a tela manda `with_variations=true` em
  `delete_preview` e `bulk_delete`; a confirmação avisa "todas as variações também serão excluídas" e lista cada uma, e o
  total conta as variações (e os catálogos sincronizados, que continuam saindo junto). Até 50 selecionados e até 200
  anúncios com as variações (`Ml::ItemDeletion::MAX_EXPANDED`). O resultado mostra cada anúncio.
- Sem esses dois filtros, a tabela continua com cada variação numa linha, como antes.
- Conferido em 25/11/2026 na LUNNA_SHOP: 686 anúncios em 223 pais (41 com variações). "Sem vendas" caiu de 399 anúncios
  para 51 pais (344 variações sem venda saíram porque o pai vende). Ex.: Base Stick Boca Rosa, 50 variações, 118 vendas.

## Replicar para outra conta (14/12/2026)
- Em Anúncios, com 2+ contas conectadas: selecione um ou mais anúncios › "Replicar para outra conta" › conta de destino.
- O Lunna (`Catalog::Publishing::Replicate`, `POST /api/items/:item_id/replicate`) lê o anúncio de origem (só leitura) e:
  usa o produto do Lunna com o mesmo SKU (ou cria um produto do Lunna com os dados do anúncio); baixa as fotos na ordem e
  guarda no cadastro do produto; monta o rascunho do Anunciar na conta de destino com título, preço, tipo, categoria (com a
  ficha do ML lida pela conta de destino), atributos (menos SKU, EAN e condição, que são de cada conta), descrição, garantia
  e frete grátis; guarda `replicated_from` e o `catalog_product_id` de origem.
- No Anunciar, o quadro "Dados desta conta" mostra a origem, o SKU próprio da conta (`data.skus`, por variação; vazio = o do
  produto) e onde conferir EAN, preço, tipo, estoque (conforme o controle da conta), frete e título, e o aviso sobre anúncios
  iguais entre contas do mesmo vendedor. Nada vai ao ML sem "Publicar"; as fotos são enviadas de novo para a conta de destino.
- Vínculo ao catálogo: o id do produto de catálogo de origem fica guardado no rascunho, mas ainda não é enviado na publicação.

## Publicar em várias contas (14/12/2026)
- No Anunciar, "Publicar em" mostra as contas do ML da empresa; marcar uma conta cria um rascunho dela no mesmo grupo
  (`data.group`; `POST/DELETE catalog_publications/:id/accounts`). O que é comum (categoria, ficha, descrição, fotos,
  medidas, garantia, regulatório) vale para todas (`propagate_common!`); título, preço, tipo, EAN, SKU (`data.skus`), frete
  e promoção são de cada conta (`PER_ACCOUNT_KEYS`). Clicar no nome da conta abre os dados dela (`?pub=<id>`).
- "Publicar em N contas" (`publish_all`): cada conta passa pela própria conferência; as que passam são publicadas, as
  outras ficam com o motivo; uma falha não desfaz as outras. O Replicar aceita uma ou várias contas de destino.
- Criar Produto com IA: até 12 fotos de referência; "Preencher com as palavras-chave encontradas" abaixo do Modelo junta as
  palavras-chave inteiras até 110 caracteres (limite do Modelo no ML), desmarcar volta ao Modelo de antes.
