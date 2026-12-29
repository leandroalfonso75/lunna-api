---
name: secao-vendas
description: Use ao alterar a página Vendas do Lunna (pedidos do Mercado Livre dos últimos 3 meses, envio, pagamento, lucro por venda, filtros e busca).
---

1. Leia `docs/secoes/vendas.md` (conta do lucro, privacidade, como os dados são baixados).
2. Código principal: `app/services/painel/sales_query.rb`, `sales_controller.rb`, `sale_issues.rb`, `app/services/ml/sync/orders.rb`, `shipments.rb` e `claims.rb`, `app/jobs/ml/sales_backfill_job.rb`; front `app/pages/vendas.vue` e `components/vendas/` (repositório `lunna-web-radar`).
3. Custo Ads = gasto do anúncio no período (`ml_ad_item_dailies`) ÷ unidades vendidas dele no período; o gasto de anúncios sem venda no período (mais o que o ML não detalha por anúncio) é "Ads sem venda" no resumo, para o total bater com a seção Ads; dia da venda não fechado deixa a venda "pendente". Cancelamento/reclamação/devolução: motivo em `Painel::SaleIssues` a partir de `cancel_detail` e `ml_orders.claims`; pedidos alterados (`order.date_last_updated`) são relidos e o envio é relido quando o pedido muda. Lucro pós Ads = lucro antes Ads − custo Ads. Frete de carrinho: vendas do mesmo envio dividem o frete do vendedor por unidade; imposto e despesas operacionais são % da receita dos itens; custo vem de `Olist::UnitCost` (ver `docs/secoes/produtos.md`).
4. Contagem: uma venda = um carrinho do ML (`pack_id`) quando houver, senão o pedido (igual ao Olist), em totais, ticket, barras por dia, gráfico e card "Hoje" da Visão geral (`Painel::Daily`). A lista segue por pedido; pedidos do mesmo carrinho trazem `cart` e o selo "Mesmo pedido · 1/2".
5. Coluna Envio: oval do logotipo do ML em toda venda e selo Full/Agência em imagem (`public/logistica/` no lunna-web-radar); demais formas em texto.
6. Respeite: Mercado Livre somente leitura (exceções: emissão da DC-e e geração de etiquetas pelos botões, `Ml::Dce` e `Ml::ShippingLabels`, pedido do dono em 28/12/2026; "somente etiqueta" sem a DACE nas contas com DC-e por `Ml::LabelSplitter`, que devolve o arquivo completo se não conseguir separar com segurança); do comprador só id, apelido, nome, CPF/CNPJ e cidade/UF (coluna Cliente, `Ml::Sync::BillingInfo`; CPF inteiro só para administrador ou com a permissão `vendas_cpf`); nunca telefone nem endereço; lucro calculado só na API.
7. Mudou regra ou arquivo? Atualize `docs/secoes/vendas.md` no mesmo commit e rode os testes com `RAILS_ENV=test` (ver CLAUDE.md).
8. Período: filtro por mês (`?month=YYYY-MM`, lista `months` com o atual primeiro); "Mês até hoje" saiu da tela.
7. Cupom do vendedor é custo de toda venda (`SalesQuery#coupons`, `mp_payments.coupon_amount`); histórico até a venda mais antiga guardada (máx. 400 dias).
9. Custo Ads da venda = gasto do anúncio no período ÷ todas as unidades vendidas dele (confirmado pelo usuário em 11/11/2026); não trocar por ACOS por venda.
10. Despesas Operacionais da venda = percentual do mês da venda (`Painel::FixedExpenseRate`), não mais sempre o padrão da empresa.
11. Rebate da tarifa (`Ml::Sync::SaleFeeRebates`, `ml_orders.sale_fee_rebate`) é só informativo (card Ganhos com Rebate): a tarifa do lucro continua a líquida. Margem de Contribuição = lucro pós Ads sem as despesas operacionais (27/12/2026).
12. Abas por situação (Todos, Em aberto, Aprovado, Faturado/Declarado, Preparando envio, Enviado, Entregue, Canceladas) = `Painel::SalesQuery::STAGE_SQL`, situação de agora no ML; DC-e só pela regra de `Ml::Dce.block_reason`, uma por envio. Nunca chame o POST de emissão nem o /shipment_labels em teste (WebMock): mudam a venda no ML de verdade (28/12/2026).
