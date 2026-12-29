# Visão geral

Primeira tela do painel: resumo da conta do Mercado Livre selecionada.

## O que mostra
- Cartões com os números principais (vendas e faturamento de hoje e dos últimos 7 dias, visitas, conversão, estoque em
  risco etc.), com a comparação com o período anterior.
- Gráfico dos últimos 15 dias.
- Alertas (o que precisa de atenção hoje), mais vendidos e vendas recentes.
- Selo de sincronização (quando foi a última leitura do Mercado Livre).

## Dados
`GET /api/painel?account_id=...` (somente leitura). Tudo calculado na API a partir de `item_metrics`, `ml_orders` e
`ml_items`, atualizados a cada sincronização do Mercado Livre (5 min).

## Arquivos
**Front (`lunna-web`)**
- `app/pages/index.vue`, `app/composables/usePainel.ts`, `app/lib/painelClient.ts`
- `app/components/painel/` → `KpiCards`, `DailyChart`, `AlertsList`, `TopSellersList`, `RecentSalesList`, `PageHeader`

**API (`lunna-api`)**
- `app/controllers/painel_controller.rb`
- `app/services/painel/` → `summary`, `kpis`, `daily`, `alerts`, `top_sellers`, `recent_sales`, `sync_status`,
  `periods`, `item_metrics` (agregação por anúncio)

## Regras importantes
- Períodos fechados no fuso de São Paulo (ver [METRICS.md](../METRICS.md)).
- Alerta e estados de cor (ok/atenção/ruim) vêm prontos da API.

## Pendências
Nenhuma conhecida.

## "Precisa da sua atenção": destino filtrado e escolha da conta (29/12/2026, pedido do dono)
- O quadro fica sempre aberto, com todos os cards (sem "Ver mais").
- Cada card abre a página já filtrada, com o mesmo número:
  - alertas dos anúncios (`Painel::Alerts`: em revisão, vendas caíram, estoque para menos de 14 dias, visitas sem venda,
    qualidade abaixo de 70, pausados que vendiam) → Anúncios com `?alert=<chave>` (chip removível, mesma regra da API;
    o estoque abaixo de 14 dias é a cobertura de cada anúncio, por isso vai para Anúncios e não para Estoque);
  - promoções abaixo da margem mínima, ofertas melhores e para revisar → Promoções, guia Anúncios, `?filtro=abaixo_minima |
    trocar | para_revisar` (chip removível; contador = resumo);
  - reclamações, perguntas e mensagens → as próprias páginas.
- Em "Todas as contas" com mais de uma conta, o card pergunta "Em qual conta você quer ver?" e mostra o número de cada
  conta (`by_account` nos alertas; promoções e atendimento lidos conta a conta). Só uma conta com o alerta, ou uma conta
  escolhida no filtro da Visão geral: vai direto. As páginas de destino são por conta.
