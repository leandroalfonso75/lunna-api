# Estoque

Seção criada em 14/11/2026 a pedido do usuário, logo abaixo de Produtos no menu. Duas abas, tudo calculado na API
(`Painel::StockQuery`, `StockController`); somente leitura.

## Full e reposição (aba padrão)
- Fonte: API "Planejamento de reposição para Fulfillment" do ML (documentação de 11/11/2026):
  `GET /marketplace/fbm/sellers/{seller_id}/user-products/replenishment?country=BR` (20 por página, sem `limit`).
  Lida a cada 6 horas (`Ml::FullReplenishmentJob`, `Ml::Sync::FullReplenishment`) e guardada em `ml_full_replenishments`
  (um registro por User Product). "Reler do Mercado Livre" (`POST /api/stock/full/sync`, admin) pede na hora.
- Por produto: estoque no Full, urgência do ML (Urgente, Esta semana, Próxima semana, Sem urgência), recomendação (repor ou
  não), quantidade sugerida e prazo, frequência de reposição, vendas de 30 dias, histórico de 6 semanas (unidades e dias
  sem estoque), selos (produto estrela, restrição no Full) e benefícios.
- Cruzamento com o Olist (pelo SKU): "No depósito" (disponível; kit = quantos kits os componentes montam, `KitResolver`),
  "Enviar já" = min(sugerido, disponível) e "Comprar" = sugerido − enviar já.
- Receita perdida (estimativa): vendas por dia com estoque (unidades das 6 semanas ÷ dias com estoque) × dias sem estoque ×
  preço do anúncio.
- Filtros: Repor (padrão), Urgente, Falta comprar, Sem necessidade, Todos no Full, Todos os produtos; busca por SKU, produto ou
  MLB. Ordem: repor primeiro, por urgência e quantidade.
- Ordenação por coluna (24/11/2026): clicar no cabeçalho ordena por Produto, No Full, Urgência, Sugerido, No depósito,
  Enviar já, Comprar ou Vendas 30 dias (`sort` = `title|stock|urgency|suggested|olist|can_send|to_buy|sold`, `dir` =
  `asc|desc`). Clicar de novo inverte. Ao abrir a página vale **Sugerido, decrescente**. Linhas sem valor na coluna (sem
  sugestão, SKU fora do Olist) ficam sempre no fim; empates seguem a ordem padrão.

## Depósito (ERP)
- Produtos do Olist com SKU (sem kits, que não têm estoque próprio, sem pais de variação e sem excluídos): disponível,
  reservado, Full, custo unitário (PEPS ou custo do cadastro), valor (depósito + Full), vendas de 30 dias no ML e cobertura
  em dias = (depósito + Full) ÷ venda por dia.
- **Kits contam para os componentes:** a venda e o estoque Full de um kit (ex.: secador + difusor) entram em cada componente,
  na quantidade do kit.
- Situação: OK, Cobertura baixa (< 15 dias), Sem estoque, Parado (com estoque e sem venda em 30 dias); "Full pede N un." quando
  há recomendação de reposição para o SKU.
- Filtros e ordenação: valor em estoque (padrão), menor cobertura, mais vendidos, SKU.

## Correção junto (14/11/2026)
- O estoque Full lido de `/inventories/{id}/stock/fulfillment` vinha zerado: a API responde `available_quantity` /
  `not_available_quantity` e a sincronização lia `available_units`. Corrigido em `Ml::Sync::FullStock` (afetava também a
  coluna Full da seção Produtos).

## Arquivos
- API: `app/services/painel/stock_query.rb`, `app/controllers/stock_controller.rb`, `app/services/ml/sync/full_replenishment.rb`,
  `app/jobs/ml/full_replenishment_job.rb`, `app/models/ml_full_replenishment.rb`, `spec/requests/stock_spec.rb`.
- Front: `app/pages/estoque.vue`, `app/types/stock.ts`, menu em `app/layouts/default.vue`.

## Filtro do Depósito (14/11/2026)

- Campo acima da lista: SKU, número do anúncio (MLB), título do anúncio ou palavra do nome do produto (várias palavras:
  todas precisam aparecer; sem acento). O anúncio de um kit acha os componentes. Os anúncios de cada SKU vêm do SKU do
  anúncio, das variações e das vendas dos últimos 95 dias (`listings_by_sku`).

## Anúncios do formato antigo no Full (14/11/2026)

- A API de reposição só lista User Products. Anúncio antigo com variações (ex.: MLB2729901870, SKUs LS-SC13-DIF-110/220)
  ficava fora. Agora cada estoque Full que não veio na lista vira uma linha (`source: "legacy"`, `user_product_id` =
  `INV:<inventory_id>`), com o anúncio, a variação (`GET /items/{id}`), o SKU da variação (o vendido nela ou SELLER_SKU),
  o estoque Full, as vendas de 30 dias e a cobertura em dias; sem recomendação do ML ("sem recomendação do ML · cobre N
  dias"). Hoje são 4 estoques (MLB2729901870 127V/220V e MLB1858068900 127V/220V).

- **Custo PEPS com o Full dos kits** (14/11/2026): o estoque Full de um kit conta como estoque dos componentes no PEPS
  (`Olist::SyncCosts#current_stock`), e o Full de um SKU também é achado pela lista de reposição (`Olist::FullStock`, SKU
  do Olist diferente do SKU do anúncio). Ex.: LS-SC13-110 = 911 no depósito + 343 no Full dentro do kit LS-SC13-DIF-110;
  o custo passou de R$ 85,75 para R$ 78,00 (ainda há saldo da entrada de 04/08/2026).

## Custo e estoque no Lunna (v0.8.0, 14/12/2026)
- **Por conta de marketplace** (Configurações › Empresa › "Custo e estoque dos produtos"): "Vêm do ERP" (como antes) ou
  "Controlados no Lunna" (quem não usa ERP: CPF, faturador do ML). Contas existentes ficaram no ERP.
- **Modo Lunna**: cada conta cuida do seu estoque. Na ficha do produto, "Lançar estoque" (Entrada, Saída, Balanço; data,
  quantidade, custo unitário, depósito, observações — os campos do Olist), uma aba por conta, histórico e saldo.
  Custo por **PEPS** (`Stock::Fifo`): saídas consomem as entradas mais antigas; o custo é o da entrada mais antiga com
  saldo. O primeiro lançamento de um produto que já tinha estoque cadastrado cria um "Saldo inicial".
- **Controle de estoque único** (no produto, dentro de "Lançar estoque"): origem Lunna (um razão só para todas as contas,
  inclusive as do modo ERP) ou ERP (todas as contas usam o ERP).
- **Baixa automática** (`Stock::SalesDeduction`): pedido pago vira Saída (uma vez por linha); cancelado vira Estorno;
  devolução entregue vira Entrada "devolução" — nunca as duas. Kits baixam os componentes × quantidade.
- **Aba Depósito**: com alguma conta no Lunna (ou produto com controle único), uma coluna de estoque por conta e o selo
  "Controle único"; produtos do Lunna fora do ERP também aparecem.
- Anunciar: o estoque do anúncio vem do razão da conta onde vai publicar; o estoque informado ali vira um Balanço.

## Montar envio Full: o que está a caminho (26/12/2026, pedido do dono)
- A sugestão do "Montar envio Full" (`Painel::FullPlan`) agora desconta o que já foi mandado ao Full e ainda não chegou:
  **Sugestão = mín(máx(ritmo × dias de cobertura − No Full − A caminho, 0), estoque disponível)**. Coluna "A caminho" no
  passo 1 (por grupo) e no passo 2 (por variação, selo "N a caminho").
- A API pública do ML **não lista os envios (inbounds) do vendedor** (testado em 26/12/2026: `/marketplace/fbm/inbounds`
  só aceita POST de criação; buscas e leitura por id dão 404/403). `/inventories/{id}/stock/fulfillment` também não traz o
  que está a caminho: o status `transfer` de `not_available_detail` é transferência entre centros do ML (unidades que já
  estão no Full e contam em "No Full"/total), não envio do vendedor.
- Por isso o envio é **registrado no Lunna** (`ml_full_inbounds`): no passo 2, "Registrar envio a caminho" grava as
  quantidades da coluna "Enviar", com nº do envio no ML (opcional) e data. Envios já criados no ML antes disso podem ser
  registrados do mesmo jeito (escolher os anúncios, ajustar "Enviar" para o que foi mandado e registrar).
- **Importar o PDF do envio do ML** (26/12/2026, pedido do dono): ao abrir o "Montar envio Full" sem anúncios, antes do
  passo 1, a pergunta "Você tem envio a caminho do Full?". "Sim" abre o anexo do PDF "instruções de preparação" que o ML gera
  na página do envio (`Inbound-<n>-preparation-instructions.pdf`; um ou mais, um por envio). `POST /api/full_inbounds/parse`
  (`Ml::FullInboundPdf`, gem `pdf-reader`) lê o número ("Frete #85194775"), o total de unidades e, por produto, o Código ML
  (inventory_id, a chave), o SKU (apoio) e as unidades; acha o anúncio da conta pelo inventory_id (anúncio ou variação) e
  depois pelo SKU, e confere a soma com o total. A prévia mostra o reconhecido e o que fica de fora; grava com o número do
  envio e a "Entrada prevista" (opcional, `expected_at`). O mesmo número não entra duas vezes (409); os envios já registrados
  aparecem na pergunta.
- **Criar o envio pelo Lunna não é possível**: `POST /marketplace/fbm/inbounds` respondeu 403 `unauthorized_user` ("The
  seller is not authorized to access this workflow") para a loja piloto em 26/12/2026; o fluxo é do Full internacional.
- **Chegada automática** (`Ml::Sync::FullInbounds`, na sincronização a cada 5 min, conferida a cada 30 min por conta, ou
  "Conferir chegada no Mercado Livre"): lê `GET /stock/fulfillment/operations/search` de cada inventory_id e soma as
  operações `INBOUND_RECEPTION` desde a data do envio (disponíveis + as que entraram indisponíveis); os recebimentos vão
  para os envios do mais antigo ao mais novo. Envio todo recebido vira "recebido"; com mais de 60 dias, "expirado"; dá para
  marcar "já chegou" ou "cancelar" à mão. A cota dessa API é curta (429 `over_quota`): no máximo 40 estoques por rodada.
- Limite conhecido: um recebimento de envio não registrado no Lunna, ocorrido depois da data de um envio registrado do mesmo
  anúncio, é contado para o registrado.
- O card "Unidades sugeridas" e a lista "Full e reposição" mostram a recomendação do próprio ML (API de reposição); o Lunna
  não recalcula esse número.
- Arquivos: `app/models/ml_full_inbound.rb`, `app/controllers/full_inbounds_controller.rb`,
  `app/services/ml/sync/full_inbounds.rb`, `app/services/ml/full_inbound_pdf.rb`, `spec/support/full_inbound_pdf_helper.rb`, `app/services/painel/full_plan.rb`, `spec/requests/full_inbounds_spec.rb`;
  front `app/components/estoque/FullPlanPanel.vue`.

## Montar envio Full: selos do Full, tradicional + catálogo e catálogo perdido (27/12/2026, pedido do dono)
- **Uma linha por estoque do Full:** anúncios que dividem o mesmo estoque (mesmo inventory_id; sem ele, mesmo produto do
  vendedor), como o tradicional e o de catálogo do mesmo produto, são uma linha só: vendas somadas, "No Full" e "A caminho"
  contados uma vez. Antes o estoque do Full contava duas vezes e cada anúncio tinha sugestão própria (ex.: Escova Gama
  Eleganza Plus, MLB7813625234 + MLB5509622865, aparecia com "2 variações", No Full 22 em vez de 11). O envio sai pelo
  anúncio que está no Full, de preferência o tradicional; a linha mostra "tradicional + catálogo".
- **Selo do Full ao lado do título:** ícone do Full se algum anúncio do grupo está no Full ("No Full hoje") ou já esteve
  (tem o Código ML/inventory_id, que o ML cria ao entrar no Full e mantém; "Já teve envio, hoje fora do Full"); senão
  "Sem envio Full" em vermelho.
- **Catálogo:** "Ganhando catálogo" ou "Perdendo catálogo · preço para ganhar R$ X" (dado de `Ml::Sync::CatalogStatus`,
  a cada 30 min). Catálogo perdendo: o ritmo de vendas desse anúncio é o menor entre o do período e o dos últimos 7 dias
  (sem venda em 7 dias, zero); o tradicional do mesmo produto segue normal. O Lunna não guarda desde quando perde.
- **Ver catálogo (29/12/2026):** abaixo do selo de catálogo, botão que abre em nova aba a página do produto de catálogo
  no Mercado Livre (`https://www.mercadolivre.com.br/p/<catalog_product_id>`), onde aparece o anúncio vencedor. A API
  manda `catalog.product_id` e `catalog.url` (o `permalink` de `/products` vem vazio, por isso o Lunna monta o link).
- **Excluir do envio no passo 2 (29/12/2026):** cada variação tem uma lixeira e cada anúncio um "Excluir anúncio". A
  variação excluída some da lista, do resumo, da planilha e do registro "a caminho" (dá para desfazer pelo "N excluídas ·
  desfazer" do anúncio); excluir todas as variações, ou o anúncio, tira o anúncio do plano e ele volta desmarcado no
  passo 1. Só na tela (front), sem mudança na API; as quantidades digitadas continuam ao tirar ou pôr anúncio.
