# Reclamações

Seção criada em 03/11/2026 a pedido do usuário: primeiro **importar tudo** o que o Mercado Livre informa sobre
reclamações; filtros e regras serão definidos depois, com os dados já no Lunna.

## O que mostra
- Lista de todas as reclamações da conta (cancelamentos, reclamações/mediações e devoluções), mais novas primeiro:
  data de abertura, tipo e etapa, nº da reclamação, venda ligada (foto, título, nº da venda, SKU, valor, comprador),
  motivo, situação (Aberta/Encerrada), quem deve agir e o prazo, e se afeta a reputação.
- **Devolução habilitada** (Sim/Não; "carregando…" antes dos detalhes): Sim quando há devolução no ML (`devolution`) ou
  uma ação do ML que a autoriza (`allow_return`, `generate_return`, `generate_return_async`). **Devolução efetivada**
  (pedido do usuário em 03/11/2026), pelo status da devolução (`/v2/claims/{id}/returns`): `delivered` → Devolvida;
  `shipped` → A caminho; `label_generated`/`pending`/`ready_to_ship` → Aguardando (ainda no prazo de postagem);
  `expired`/`cancelled`/`failed`/`not_delivered` → Não devolvida. Autorizada sem devolução gerada: Aguardando se a
  reclamação está aberta, Não devolvida se encerrada. A devolução é sempre consultada (404 = não há): o ML nem sempre
  marca "return" em `related_entities` de reclamação encerrada (até 03/11 isso deixava devoluções de fora; refeito).
- **Reembolso** (pedido do usuário em 03/11/2026): pelos pagamentos da venda (`transaction_amount_refunded` x
  `transaction_amount`): Reembolso integral, Reembolso parcial (com o valor e o pago) ou Sem reembolso ("até agora" se a
  reclamação está aberta). Venda fora do Lunna: pelo que a reclamação registra (resolução esperada `partial_coverage`/
  `partial_refund` aceita → parcial; `refund` aceita, `status_money: refunded` da devolução ou resolução
  `payment_refunded` → integral; senão, sem).
- **Custo com frete** (frete da devolução): Não quando não houve devolução ou ela não foi postada (expirou/cancelada);
  Sim quando foi entregue ou está a caminho; "Sim (previsto)" quando a etiqueta existe e ainda não foi postada. Valor:
  o que o ML informa na mensagem ("custo do frete da etiqueta de devolução ... R$ X", `return_shipping.stated_cost`,
  lido na importação) ou, sem isso, o custo do envio de retorno que ficou com o vendedor (`/shipments/{id}/costs`,
  `receiver.cost`, em `ml_claims.return_shipping`). Quando o ML aplicou cobertura na reclamação (`applied_coverage`), a
  tela avisa "cobertura do ML": o custo pode ter sido reembolsado ao vendedor (em 03/11, 97 de 101 casos com frete).
- **Período** (pela data de abertura, como em Vendas; pedido do usuário em 03/11/2026): Todas (padrão), Hoje, Ontem,
  7, 30, 60 dias, 3 e 12 meses, **Mês** (lista com todos os meses que têm reclamação, o atual primeiro) ou datas
  escolhidas (sem o limite de 92 dias de Vendas: as reclamações vêm desde 2020). API: `period`, `month=YYYY-MM` ou
  `from`/`to`; a resposta traz `period` e `months`.
- **Ordenação** clicando no título: Aberta em, Reclamação (tipo), Motivo, Situação, Devolução habilitada, Devolução
  efetivada, Reembolso, Custo com frete (pelo valor) e Reputação; clicar de novo inverte. API: `sort` (date, type,
  reason, status, return_enabled, return_state, refund, freight, reputation) e `dir`. Como devolução, reembolso e
  frete são calculados, a lista inteira do período é montada e ordenada antes de paginar (~0,2 s para 2.481);
  reclamação ainda sem detalhes vai para o fim em qualquer ordem.
- **A atender** (pedido do usuário em 03/11/2026): botão grande abaixo do período, com contador e ponto pulsante quando
  há pendência. "A atender" = reclamação aberta em que o ML aguarda o vendedor (`detail.action_responsible` seller/
  respondent ou ação obrigatória do vendedor em `players[respondent].available_actions`). Ao lado, "Abertas" (todas as
  abertas, com quantas o vendedor pode responder). As duas visões mostram cartões, pelo prazo (as que aguardam o
  vendedor primeiro): prazo com contagem (vermelho < 24 h e amarelo < 72 h só quando o prazo é do vendedor), quem age,
  motivo, o que o comprador quer (resolução esperada), reputação, custos (reembolso, frete da devolução, cobertura do
  ML), devolução, ações liberadas pelo ML, "o que fazer" do ML e a última mensagem. API: `view=atender|abertas`;
  contadores em `attention` (to_attend, open, can_reply), sempre sobre todas as abertas.
- **Responder** (escrita no ML, não se desfaz): `POST /api/claims/:id/reply` (admin, `receiver_role` complainant ou
  mediator, `message` até 3.500 caracteres, `confirm: true`), `Painel::ClaimReply` →
  `POST /post-purchase/v1/claims/{id}/actions/send-message`. Só para quem o ML libera agora (ação
  `send_message_to_complainant`/`send_message_to_mediator` do vendedor). Na tela: botão "Responder" quando a reclamação aguarda o vendedor, ou "Responder (opcional)" (mais discreto) quando não
  há obrigação de resposta → destinatário e texto
  → "Enviar resposta" → "Confirmar envio ao Mercado Livre" (segundo clique, com aviso). Cada envio fica em
  `ml_claim_replies` (quem, quando, para quem, texto, sent/failed, erro) e a reclamação é relida em seguida. Testado só
  com respostas simuladas; o primeiro envio real confirma se o app do Lunna tem permissão de escrita em reclamações
  (403 = falta liberar no DevCenter).
- **Contestar** (assistente de contestação, pedido do usuário em 03/11/2026): botão ao lado de "A atender"/"Abertas",
  com quantas estão pendentes e quantas vencem em 7 dias. Lista as reclamações que **afetam a reputação**, com detalhes
  importados e abertas há menos de **60 dias** (prazo do ML para contestar), pela data-limite (abertura + 60 dias).
  Cada uma é classificada num grupo (`Painel::ClaimContest#group_for`, nesta ordem): **Decisão a seu favor** (resolução
  com `benefited` respondent; força alta), **Produto não devolvido** (devolução `expired`/`cancelled`; alta),
  **Decisão do depósito do ML** (`resolution.reason` warehouse_decision; alta), **Venda Full** (envio `fulfillment`;
  média), **Produto x anúncio** (motivos de item diferente/faltando/com defeito em relação ao anúncio; média) e
  **Envio pelo vendedor** (o resto; baixa). As provas saem só dos dados do ML e da venda (datas de abertura, envio e
  entrega, quem abriu a mediação, resolução e cobertura, devolução e rastreio, o relato do comprador registrado pelo
  mediador, mensagens do vendedor). O texto sugerido é por grupo (introdução com nº da reclamação e da venda, argumento,
  "Agradeço a análise."); no Full o argumento muda com o motivo (dano → transporte do ML; item diferente → separação
  no depósito; outros → análise do produto devolvido) e cita quando o mediador registrou que a embalagem não estava
  danificada. Na tela: provas, texto editável ("Voltar ao sugerido", "Copiar texto"), link da venda no ML, aviso
  quando a mediação ainda está aberta, filtro por grupo e o andamento (Pendente, Contestada, Aceita, Negada) com
  "Marcar como contestada". **O Lunna não envia a contestação** ao ML: guarda status, texto usado, quem e quando em
  `ml_claim_contests` (uma por reclamação; apagada junto com a conta). API: `GET /api/claims/contests` →
  `claims` + `summary` (total, pending, contested, by_group e due_7d só das pendentes, by_status);
  `PATCH /api/claims/:id/contest` (admin; `status`, `text`).
  Duas guias (pedido do usuário em 04/11/2026): **A contestar** (pendentes, pelo prazo) e **Contestadas** (em destaque;
  status diferente de pendente, mais recentes primeiro). As contestadas continuam na lista mesmo depois dos 60 dias ou
  se o ML tirar a reclamação da reputação. No card contestado, no lugar de "Andamento" fica **Situação** em destaque:
  azul = Aceita pelo ML, vermelho = Negada pelo ML, âmbar = Contestada (aguardando o ML), com "Atualizar" para mudar.
  **Aprender com o que deu certo** (pedido do usuário em 04/11/2026): o texto salvo de uma contestação **aceita** vira o
  texto sugerido das pendentes do **mesmo grupo e motivo** (a aceita mais recente; troca nº da reclamação, da venda e
  título). O card avisa "Texto baseado na contestação aceita #X" e oferece "Usar o texto padrão" (`generic_draft`).
  Outro grupo não reaproveita, porque o texto traz fatos do caso (ex.: "venda pelo Full"). Vale o texto **salvo no
  Lunna**: se o texto enviado no ML foi editado lá, cole-o no card e salve, senão o modelo é o texto padrão.
  **Peculiaridades do caso** (regra do usuário, 04/11/2026: mesmo com modelo, sempre analisar o caso e acrescentar,
  tirar ou adaptar texto): as frases que dependem de fatos (`ADDONS`: embalagem intacta segundo o mediador; produto já
  devolvido) são retiradas do texto-modelo e recolocadas conforme os fatos deste caso (`traits`), e o card lista o que
  difere do caso-modelo (embalagem, devolução, cobertura do ML, produto/SKU, relato do comprador) em "Peculiaridades
  deste caso (revise o texto)". Nova frase dependente de fato entra em `ADDONS` + `traits_for`.
- **Resolver pelo Lunna** (pedido do usuário em 04/11/2026), como no ML: "Responder" abre as opções (não mais o campo de
  mensagem direto): **Enviar mensagem ao comprador** (ou ao mediador), **Oferecer devolução** (`allow_return` →
  `POST .../expected-resolutions/allow-return`), **Reembolsar o dinheiro** (`refund` → `.../expected-resolutions/refund`),
  **Oferecer reembolso parcial** (só se o ML libera `allow_partial_refund`; valores de `GET .../partial-refund/available-offers`,
  `POST .../expected-resolutions/partial-refund` com `percentage`) e **Falar com o Mercado Livre** (`open_dispute` →
  `POST .../actions/open-dispute`, mediação). Só aparecem as que o ML libera ao vendedor (`resolve_actions` na lista);
  sem nenhuma, o botão vira "Resolver no Mercado Livre" (abre a venda no ML em outra guia). Cada ação explica o efeito e
  pede segundo clique ("Confirmar no Mercado Livre"). API: `POST /api/claims/:id/resolve` (admin, `action_name`,
  `percentage`, `confirm: true`), `GET /api/claims/:id/partial_refund_offers`; `Painel::ClaimAction`; registro em
  `ml_claim_actions` (quem, quando, ação, resultado) e a reclamação é relida em seguida. Antes de "Oferecer devolução", o card
  mostra o frete da devolução para o vendedor (`GET /api/claims/:id/return_cost` → ML `.../charges/return-cost`: grátis ou o valor).
- **Devoluções** (card ao lado de Contestar; pedido do usuário em 05/11/2026): as devoluções liberadas pelo ML (com
  devolução gerada, ou autorizada por `allow_return`/`generate_return`), no período escolhido, em quatro guias
  (`Painel::ReturnsQuery`, `GET /api/claims/returns?period|month|from|to`):
  - **Expiradas:** liberadas e não efetivadas — devolução `expired`/`cancelled`/`failed`/`not_delivered`, ou autorizada
    sem devolução gerada com a reclamação encerrada (o comprador perdeu o prazo ou desistiu). Sem custo: a etiqueta não
    foi usada, então o custo de devolução não conta.
  - **Sem custo:** devolvidas (`delivered`) sem nenhum custo para o vendedor.
  - **Com custos:** devolvidas com custo, itemizado por linha: **Frete de envio retido** (o ML cobrou o frete da venda e
    não reintegrou), **Frete de devolução**, **Tarifas da venda não devolvidas** (custo por vender/cobrar, taxa de
    recebimento/parcelamento não canceladas), **Reembolso parcial dado ao comprador** (resolução `partial_refund`
    aceita, `seller_amount`) e **Outras cobranças** do extrato ligadas à venda depois da abertura da reclamação.
  - **Em andamento:** etiqueta gerada / a caminho (ainda sem resultado).
  Fontes: (1) `ml_claims.return_cost` = `GET /post-purchase/v1/claims/{id}/charges/return-cost` (o que o ML cobra do
  vendedor por aquela devolução; 0 = grátis; lido na importação dos detalhes quando há devolução e preenchido para as
  265 existentes em 05/11); o custo do envio de retorno (`/shipments/{id}/costs`, `return_shipping`) é só o valor da
  etiqueta e **não** serve para saber o que foi cobrado. (2) **Extrato de faturamento** da conta
  (`Ml::Sync::BillingCharges`, `GET /billing/integration/periods/key/{KEY}/group/ML/details`, período aberto e o
  anterior, 1.000 linhas por página, **limite do ML de 5 chamadas/min** → pausa de 13 s; uma vez por dia na
  sincronização; tabela `ml_billing_charges`, ligada à venda por `sales_info[0].order_id` e ao envio por
  `shipping_info.shipping_id`). Categoria pelo código do ML: devolução `DSDB`/`XDED`/`XDID`; envio `FFE`/`XDE`/`FFI`;
  venda `VVML`/`VVPRC`/`VVFNU`/`VVFN`/`FONPN` (prefixo C = cobrança, B = bonificação/cancelamento). Custo da categoria =
  cobranças − bonificações da mesma venda/envio; frete de envio e tarifas só contam como custo se a venda foi
  desfeita (dinheiro devolvido). Frete de devolução: a cobrança do extrato quando já existe, senão `return_cost`.
  Venda sem linha no extrato (anterior aos períodos guardados): o card avisa "frete de envio: sem linhas no extrato".
  Resumo no topo (custo total, por tipo, dinheiro devolvido, motivos que mais custam), ordenação (recentes, maior custo,
  maior reembolso), o extrato de cada venda ao abrir a linha e exportação CSV da guia. Em 05/11/2026: 65 expiradas,
  142 sem custo, 54 com custos (R$ 2.609,21: devolução R$ 2.306, envio retido R$ 295, tarifas R$ 8) e 17 em andamento.
- Busca por nº da reclamação ou da venda, comprador (apelido ou nome), produto, SKU ou motivo. Paginação de 50.
- Linha de andamento da importação (total, abertas, quantas já têm detalhes completos, quando a lista foi lida).
- Ao clicar: o detalhe completo — o que fazer e prazo (`detail`), venda, mensagens (texto sem HTML; fotos e PDFs
  anexados aparecem desde 29/12/2026, ver abaixo), histórico da situação, ações, resolução esperada, evidências,
  devolução, partes que o ML não devolveu na última leitura e, recolhido, os dados completos como vieram da API.
- Venda fora dos 3 meses guardados no Lunna aparece como "fora do Lunna" (a reclamação existe, a venda não).

## Dados e atualização (`Ml::Sync::ClaimsCenter`, dentro da sincronização do ML)
- **Lista:** `/post-purchase/v1/claims/search` com o vendedor como `respondent`, 100 por página. Completa na primeira vez
  e uma vez por dia (`ml_accounts.claims_full_listed_at`); nas demais rodadas, ordenada por `last_updated` e só até a
  última leitura (`claims_listed_at`). A primeira lista (03/11/2026) trouxe 2.481 reclamações, desde 18/04/2020
  (1.530 mediações, 902 cancelamentos, 49 devoluções), em ~2 minutos.
- **Detalhes:** 30 por rodada, mais novas primeiro (reclamação nova ou alterada, e aberta a cada 1 hora):
  `/claims/{id}` (completa), `/detail`, `/messages`, `/status_history`, `/actions-history`, `/expected-resolutions`,
  `/evidences`, `/changes`, `/affects-reputation`, `/v2/claims/{id}/returns` (só com devolução) e
  `/claims/reasons/{id}` (motivo em texto, em cache por 7 dias). 404 = parte que não existe para a reclamação; outro
  erro numa parte fica em `detail_errors` e não impede o resto; 401/403 na reclamação para a rodada.
- Tabela `ml_claims` (uma linha por reclamação, `claim_id` único por conta; apagada junto com a conta): colunas para
  filtrar (tipo, etapa, situação, motivo, datas, quem age, prazo, reputação, pedido) e jsonb com tudo o que a API
  devolve (`raw`, `detail`, `messages`, `status_history`, `actions_history`, `expected_resolutions`, `evidences`,
  `changes_log`, `reputation`, `devolution`, `reason`).
- **Reputação:** `/affects-reputation` responde `affects_reputation` como **texto** ("affected" / "not_affected"), não
  como verdadeiro/falso. `affects_reputation` (booleano) = `ClaimsCenter.reputation_flag` (affected → true,
  not_affected → false, outro valor → nil) e o texto original fica em `reputation_status`. Até 03/11/2026 15h o texto era
  convertido direto e "not_affected" virava "Afeta" (corrigido pela migration `AddReputationStatusToMlClaims`, que
  recalculou tudo a partir do jsonb `reputation`; conferido com a venda #2000019300486644, que não afetou a reputação).
- Venda ligada: pelo pedido (`resource: order`) ou pelo envio (`resource: shipment` → `ml_orders.shipping_id`).
- No Mercado Livre o Lunna só responde (ver Responder); não anexa, não contesta nem age de outra forma nas reclamações.
- O resumo antigo de reclamações dentro das vendas (`ml_orders.claims`, `Ml::Sync::Claims`, motivo na lista de Vendas)
  continua igual.

## API
- `GET /api/claims?account_id=&q=&page=&per_page=&period=|month=|from=&to=&sort=&dir=` → `claims`, `total`, `page`, `per_page`,
  `sort`, `dir`, `period`, `months`, `import`.
- `GET /api/claims/:id?account_id=` → a reclamação com tudo (`messages`, `status_history`, `actions_history`,
  `expected_resolutions`, `evidences`, `changes`, `reputation`, `devolution`, `reason_info`, `resolution_raw`, `raw`).

## Arquivos
- API: `app/services/ml/sync/claims_center.rb`, `app/services/ml/sync/billing_charges.rb`, `app/services/painel/claims_query.rb`,
  `app/services/painel/returns_query.rb`, `app/services/painel/claim_contest.rb`,
  `app/services/painel/claim_reply.rb`, `app/controllers/claims_controller.rb`, `app/models/ml_claim.rb`, `MlClaimContest`, `Ml::Client#claims_search`/`#claim_sub`; testes `spec/services/ml/sync/claims_center_spec.rb`,
  `spec/requests/claims_spec.rb`.
- Front (`lunna-web-radar`): `app/pages/reclamacoes.vue`, `app/components/reclamacoes/ClaimDetailPanel.vue`,
  `ClaimAttentionCard.vue`, `ClaimContestCard.vue`, `ReturnsPanel.vue`, `app/types/claims.ts`; item "Reclamações" no menu, logo abaixo de Vendas.

## Próximos passos (a definir com o usuário)
- Filtros (tipo, situação, etapa, quem age, prazo, reputação, período, produto) e regras (alertas de prazo, custo das
  reclamações, motivos mais frequentes por produto).

## Atualizações de 06/11/2026

- "Última mensagem" mostra o texto inteiro com rolagem (não corta em 3 linhas).
- **A atender** (revisto em 09–10/11/2026): reclamação aberta em que o ML aguarda o vendedor
  (`detail.action_responsible` seller/respondent) ou com ação obrigatória. Não exige `available_actions`: recém-aberta
  pode vir sem ações. Comprador aceitou a solução e não há o que fazer → fica só em Abertas (regra do usuário).
- Detalhes: 401 "not available for Claims 1.0" numa parte não trava a releitura das demais; as abertas são relidas primeiro.

## Atualizações de 09–10/11/2026

- **Releitura:** abertas a cada 15 min; as que aguardam o vendedor a cada rodada (4 min), com prioridade.
- **Sem ação liberada pela API** mas aguardando o vendedor: o card mostra o aviso `ml_only` com link para responder no
  painel do ML (o ML recusa o envio pela integração com "send message is not allowed").
- **Depois de responder:** `Ml::ClaimRefreshJob` relê na hora, +10 s e +60 s; a tela recarrega a lista 12 s depois.
- **"Já respondi no Mercado Livre":** `POST /api/claims/:id/refresh` relê a reclamação na hora (sai do A atender assim
  que o ML registrar).
- Aviso quando o envio ainda não foi liberado pelo ML.

## Tipo de envio e nota de devolução (13/11/2026)

- Cada reclamação mostra o tipo de envio da venda (Full, Agência, Flex, Coleta) na lista e no card A atender.
- **Nota de Devolução** (última coluna do card Devoluções): `ml_claims.return_invoice`, lida na rodada de sincronização
  (`Ml::Sync::ReturnInvoices`, 40 por rodada, cada devolução sem nota reconferida a cada 6 h). Só para devoluções
  efetivadas (produto voltou):
  - Full: a última nota do envio da venda no ML (`/users/{id}/invoices/shipments/{shipping_id}`) quando é
    "Devolução de mercadorias" (`fiscal_data.transaction_type = devolution`), ex.: 022615-1;
  - Agência/Flex: nota de entrada no Olist (`GET /notas?tipo=E`) do mesmo comprador (CPF/CNPJ ou, sem documento, nome),
    emitida a partir da abertura da reclamação, de preferência com o SKU da venda, ex.: 001215-2.
  - Sem nota: "SEM NOTA" e, no Full, o link "emitir nota" (abre o Detalhe da venda no ML). Antes de voltar: "aguardando a
    chegada"; expirada: "—"; venda fora do Lunna: "sem dados da venda".
- Aba **Sem nota de devolução**: só as efetivadas com SEM NOTA.

- **Notas antigas do Full** (correção de 13/11/2026): em vendas mais antigas o ML não liga a nota de devolução ao envio
  (a consulta por envio só devolve a nota de venda; ex.: venda 2000016228169414, nota 011298-1 de 16/06). Uma vez por dia
  (`Ml::ReturnInvoicesArchiveJob`, 5h) o Lunna pede o "download em lote de documentos fiscais" do ML (`POST /archives`,
  invoice-bra, só notas de devolução autorizadas) dos meses das devoluções do Full sem nota (do fechamento até 3 meses
  depois, até 17 meses atrás) e lê os XMLs (o nome do arquivo traz o número da venda; `ZipReader`, sem gem). Meses
  passados já lidos ficam em `ml_accounts.return_invoice_months`. É pedido de exportação: não altera nada na conta.

- **Carrinho e janela** (correção de 13/11/2026): em venda de carrinho o arquivo do lote vem com o número do carrinho
  (`pack_id`), não o do pedido (vendas 2000018015909876 e 2000017293755838, notas 017681-1 e 014073-1); a busca casa pelos
  dois. A janela de meses vai da abertura da reclamação até 3 meses depois do fechamento (a nota pode sair antes do
  fechamento da devolução). Conferido também: retorno de mercadoria não entregue e retornos de depósito não trazem
  notas dessas devoluções.

- **"Ok, nota de retorno emitida"** (13/11/2026): botão ao lado de SEM NOTA. Tira a devolução da lista na hora
  (`POST /api/claims/:id/return_invoice_declared`, `ml_claims.return_invoice_declared_at`; `DELETE` desfaz). A leitura de 5
  em 5 minutos já confere de novo; a rodada diária (5h) confere pelo envio, pelo Olist e pelo lote e marca
  `return_invoice_confirmed_check_at`. Se a nota não for achada nela, volta para SEM NOTA com o aviso "marcada como
  emitida, mas não encontrada". Não envia nada ao ML.

## "Já respondi no Mercado Livre" tira de A atender (16/11/2026)

- O botão relê a reclamação e marca `ml_claims.attended_at`: ela sai de "A atender" na hora, mesmo que o ML ainda aponte o
  vendedor como responsável (ex.: #5612146311, ação obrigatória de confirmar o envio do item em falta). Continua em
  "Abertas". Volta para "A atender" só se chegar mensagem nova do ML ou do comprador depois do clique
  (`Painel::ClaimsQuery.attended?`).

## Contestação com IA lendo o caso inteiro (17/11/2026, pedido do usuário)

- O texto-modelo por grupo era genérico (ex.: tratava "a ponta do secador derreteu no uso" como dano de transporte do
  Full). Agora a IA (`Ai::ClaimContestDraft`, chave da OpenRouter da empresa) lê o caso inteiro (`ClaimContest#case_text`):
  motivo, situação no ML, venda/produto/envio, soluções esperadas, provas do Lunna, todas as mensagens em ordem (o relato
  do comprador vem no resumo do assistente do ML) e as contestações já aceitas pelo ML como referência.
- Escolhe o argumento que combina com o relato (garantia do fabricante e solução rápida para defeito no uso; Full só
  para dano na entrega, item trocado ou peça faltando; produto não devolvido; decisão do ML etc.), só com fatos dos
  dados, e devolve também o argumento, o que anexar no ML e os pontos fracos (`ml_claim_contests.ai_*`).
- Tela (Contestar): o texto da IA vira o sugerido, com "Refazer com IA" (`POST /api/claims/:id/contest/ai`); o texto
  padrão continua em "Usar o texto padrão". Nada é enviado ao ML.
- `Ml::ClaimContestDraftsJob` (a cada hora) escreve as pendentes que ainda não têm texto da IA ou cuja reclamação mudou.
  Em 17/11/2026 as 12 pendentes foram reescritas.

## Respondeu pelo Lunna, sai de A atender na hora (24/11/2026)

- Caso #5619298052: a resposta "Devolução com reembolso total" foi enviada pelo Lunna às 17:30:01, mas a reclamação
  continuou em "A atender". O ML só passou a vez para o comprador depois de alguns segundos, e a releitura de +10 s ficou
  na fila atrás da sincronização da conta (~3 min, worker com 1 thread). Ela só rodou às 17:31:56.
- Agora responder (`Painel::ClaimReply`) ou agir (`Painel::ClaimAction`) pelo Lunna marca `attended_at`, como o botão
  "Já respondi no Mercado Livre": a reclamação sai de "A atender" na hora e continua em "Abertas". Volta se chegar
  mensagem nova do ML ou do comprador.
- A confirmação automática do assistente do ML ("Entendido. Vamos oferecer…"), que chega até 60 s depois da mensagem do
  vendedor, não conta como mensagem nova (`ClaimsQuery::AUTO_REPLY_WINDOW`).
- `Ml::ClaimRefreshJob` roda na fila `claims`, com um worker próprio (`config/queue.yml`), e não espera mais a sincronização.

## Fotos do comprador e anexo na resposta (29/12/2026)

- **Fotos e PDFs das mensagens:** cada mensagem (no detalhe e na última mensagem do cartão "A atender") mostra os
  anexos. Foto vira miniatura que abre grande ao clicar; PDF e outros viram link que abre numa nova guia.
  O arquivo vem de `GET /api/claims/:id/attachments/:filename`. O Lunna busca no ML
  (`GET /post-purchase/v1/claims/{id}/attachments/{filename}/download`, só leitura) a cada pedido, sem guardar, e o
  navegador guarda em cache por um dia (`Cache-Control: private`). Só são servidos arquivos que aparecem nas mensagens
  importadas daquela reclamação, e o token do ML não sai do servidor. Tipos fora de imagem/PDF vão como download.
- **Anexo na resposta:** no formulário "Enviar mensagem", o botão "Anexar arquivo" sobe o arquivo ao ML na hora
  (`POST /api/claims/:id/attachments` → `POST /post-purchase/v1/claims/{id}/attachments`, multipart `file`; o ML
  devolve `filename`). Nada chega ao comprador antes de enviar a resposta com confirmação, que leva os nomes em
  `attachments` (`POST .../actions/send-message`). Regras iguais às das Mensagens (`Ml::AttachmentData`): JPG, PNG ou
  PDF, até 5 MB cada, até 5 por resposta. Espaços no nome viram `_` (o ML só aceita letras, números, ponto, hífen e
  sublinhado). Os nomes ficam em `ml_claim_replies.message`, como `[anexos: ...]`.
- **Ordem dos botões no cartão:** primeiro "Responder", depois "Já respondi no Mercado Livre".
