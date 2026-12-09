# Seções do Lunna

Cada item do menu lateral do Lunna tem um documento aqui, com o que a seção faz, de onde vêm os dados, as regras de
negócio e os arquivos envolvidos (no front, `lunna-web`, e na API, `lunna-api`). Antes de mexer em uma seção, leia o
documento dela; ao mudar uma regra, atualize o documento no mesmo commit.

| Menu | Documento | Resumo |
|---|---|---|
| Visão geral | [visao-geral.md](visao-geral.md) | Números do dia, alertas e vendas recentes da conta do Mercado Livre |
| Produtos | [produtos.md](produtos.md) | Produtos do Olist ERP: preços, custo (PEPS e kits), estoque Olist + Full |
| Produtos › Criar Produto com IA | [produtos-ia.md](produtos-ia.md) | Cadastro de produto no Lunna (simples; com variações, até 3 tipos combinados, "Repetir em todas" e planilha de SKU/EAN; kit comum ou 1 produto com variações + 1 simples, com preço sugerido pela soma dos preços cheios e componentes/fotos como referência) com rascunho pela IA, Para conferir e fiscal só como sugestão; imagens e exportação para o ERP nas próximas etapas |
| Estoque | [estoque.md](estoque.md) | Depósito (Olist) com valor, vendas e cobertura; Full com as recomendações de reposição do ML (urgência, quantidade, prazo, dias sem estoque, enviar já x comprar) |
| Anúncios | [anuncios.md](anuncios.md) | Tabela de anúncios do Mercado Livre com lucro antes Ads por unidade; aba Catálogo (sincronizado com tradicional, ganhando/perdendo) |
| Vendas | [vendas.md](vendas.md) | Vendas dos últimos 3 meses do Mercado Livre, com envio, pagamento e lucro por venda |
| Reclamações | [reclamacoes.md](reclamacoes.md) | Todas as reclamações do Mercado Livre (cancelamentos, mediações, devoluções) com devolução, reembolso, frete e reputação; "A atender" com resposta e resolução no ML (devolução, reembolso total/parcial, mediação); assistente de contestação (A contestar / Contestadas); card Devoluções (expiradas, sem custo, com custos itemizados pelo extrato do ML, nota de devolução e aba Sem nota de devolução); tipo de envio em cada reclamação |
| Perguntas | [perguntas.md](perguntas.md) | Perguntas dos compradores no ML: responder pelo Lunna, sugestão de resposta pela IA (dados, fotos e respostas do mesmo SKU), respostas padrão, excluir |
| Mensagens | [mensagens.md](mensagens.md) | Mensagens de pós-venda com os compradores (sem reclamações): responder (até 350 caracteres), respostas padrão próprias, excluir da lista |
| Ads | [ads.md](ads.md) | Campanhas e anúncios de publicidade (Product Ads) dos últimos 3 meses, com ACOS, ROAS e investimento (lista de anúncios pela soma diária, igual a Vendas; Vendas atribuídas (ML) x Vendas reais e Ads por venda real); Análise com ROAS Objetivo em degraus e Histórico de Ações |
| Promoções | [promocoes.md](promocoes.md) | Central de Promoções do ML por anúncio. Regra simples (desde 09/12/2026): o Lunna escolhe pelo lucro em R$ sem centavos e menor preço, troca só baixando o preço; tela Resumo / Anúncios / Histórico com "Precisa de você" por tipo, Ciente por promoção, Resolvido (sem custo) e caixa das variações; limite com data, teto de desconto; trava de escrita local `LUNNA_ML_PROMO_WRITES=off` |
| Financeiro | [financeiro.md](financeiro.md) | DRE do período x período anterior (receita, custos, tarifas, fretes, cupons, impostos, Full, devoluções, créditos, Ads), indicadores de saúde, gráficos, extrato do ML, conciliação, Despesas Operacionais mensais (Incluir Despesas) e Repasses do Mercado Pago |
| Curva ABC | [curva-abc.md](curva-abc.md) | Classificação dos anúncios por faturamento, margem e plano com IA; ações com medidas, preço e frete com margem; gerar fotos com IA (OpenRouter), ordenar e publicar no anúncio |
| Radar Mercado Livre | [radar-ml.md](radar-ml.md) | Consulta de anúncios coletados do Mercado Livre, com histórico de pesquisas |
| Configurações | [configuracoes.md](configuracoes.md) | Empresa, impostos e margem, usuários e permissões por seção, contas do Mercado Livre, ERP |
| Assinatura / Criar conta / Painel do Lunna | [assinaturas.md](assinaturas.md) | Cadastro de novas contas com teste grátis (mensal/anual), situação da assinatura e bloqueio, painel do administrador do Lunna (clientes, assinaturas, preços) |

## De onde vêm os dados

- **Mercado Livre:** `Ml::Sync::*` lê a conta a cada 5 minutos (anúncios, pedidos, visitas, qualidade, tarifas, frete e
  estoque Full) e grava no banco do Lunna. Somente leitura.
- **Vendas e envios:** pedidos dos últimos 3 meses e o envio de cada um (frete, rastreio, etapas) vêm da mesma leitura
  do Mercado Livre; o envio é completado 60 pedidos por rodada (ver [vendas.md](vendas.md)).
- **Reclamações:** `Ml::Sync::ClaimsCenter`, dentro da mesma leitura: lista completa uma vez por dia (incremental nas
  demais) e detalhes 30 por rodada (ver [reclamacoes.md](reclamacoes.md)). Escritas no ML: responder e resolver a
  reclamação (admin, com confirmação e registro). A contestação é feita pelo vendedor no ML; o Lunna sugere o texto e guarda o
  andamento.
- **Publicidade (Ads):** campanhas, anúncios em campanha e métricas por dia; leitura completa a cada 3 horas e ontem/hoje
  a cada 30 minutos (ver [ads.md](ads.md)).
- **Olist ERP:** `Olist::SyncProducts` lê produtos, preços e estoque a cada 3 minutos; `Olist::SyncCosts` lê as
  movimentações de estoque (para o custo PEPS). Escrita no Olist (preço e estoque) existe na API, só para
  administradores, com confirmação e registro.
- **Regras de negócio moram na API.** O front só exibe, formata e manda filtros (exceção temporária: os filtros do Radar
  rodam no navegador sobre uma base estática; ver [radar-ml.md](radar-ml.md)).

## Como trabalhamos

- Uma branch por assunto (`feature/...`), commits pequenos em português, pull request quando estiver pronto.
- Nada vai para o GitHub, nem para produção, sem o dono pedir (a branch `feature/anuncios-lucro` já foi enviada, sem pull request).
- Testes da API sempre com `RAILS_ENV=test` (ver `CLAUDE.md`); rodar sem isso cai no banco de desenvolvimento.
- Lucro antes Ads (Anúncios e Vendas): receita − custo − tarifa − frete − despesas operacionais (3%) − imposto (11,3%); custo do Olist
  conforme [produtos.md](produtos.md).
- Segredos (`.env`, tokens) nunca entram nos commits.

Documentos de base: [SPEC.md](../SPEC.md), [DECISOES.md](../DECISOES.md) (prevalece sobre a SPEC) e
[METRICS.md](../METRICS.md).

## Pontos vermelhos do menu (09/11/2026)

`GET /api/attention` (`attention_controller.rb`) conta o que aguarda o vendedor: reclamações em "A atender", perguntas sem
resposta e conversas abertas com a última mensagem do comprador. O layout (`useAttention`) relê a cada minuto e ao trocar
de página ou conta e mostra um ponto vermelho piscante ao lado de Reclamações, Perguntas e Mensagens.
