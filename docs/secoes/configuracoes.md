# Configurações

Cadastros da empresa e das contas conectadas.

## Abas
- **Empresa:** nome, **Impostos e margem** (`tax_pct`, margem mínima, margem máxima nas promoções (`max_margin_pct`, opcional), cortes da Curva ABC, limites de variação) e a IA
  (chave e modelo do OpenRouter, por empresa). A rotina automática das Promoções (liga/desliga, modo, horário e dias)
  e as demais regras da automação ficam na aba **Promoções** desta tela (`components/settings/PromocoesTab.vue`, `PATCH /api/company` com `promo_*`), desde 30/10.
  Desde 27/12/2026 a aba não tem mais a escolha da regra (só existe uma; a regra "Anterior" foi retirada e pode ser
  recuperada pelo git), nem "Permitir reduzir o preço mesmo com redução da margem" (e a tolerância) nem "Permitir o
  aumento do preço": `promo_engine`, `promo_allow_margin_drop`, `promo_margin_drop_tolerance` e
  `promo_allow_price_increase` não são mais aceitos nem devolvidos pela API (colunas no banco, sem uso).
- **Anúncios:** base do custo de Ads por unidade (últimos 7, 15 ou 30 dias fechados; `companies.ads_cost_days`),
  usada em Anúncios (Custo Ads, Lucro pós Ads) e em Promoções (margem pós Ads).
- **Ads:** limite máximo de investimento diário em Product Ads (`companies.ads_daily_budget_max`, R$, opcional, soma
  dos orçamentos diários das campanhas ativas), teto que as sugestões de estrutura de campanhas (Ads → Análise)
  respeitam: campanha nova sempre com orçamento diário e ROAS Objetivo a preencher; se não cabe, redução de orçamento
  de outra campanha.
- **Contas:** contas do Mercado Livre conectadas (conectar e remover). A conta é conectada por OAuth.
- **Empresa › Excluir conta** (só o usuário principal; ver [assinaturas.md](assinaturas.md)): apaga a conta e todos
  os dados, com aviso das consequências e confirmação por nome da empresa e senha.
- **Usuários:** administradores e membros da empresa. Desde 08/12/2026:
  - **Permissões por seção** do menu (só membros; administrador tem tudo): Sem acesso, Só ver, Ver e alterar; e a
    permissão extra "Ver CPF/CNPJ completo do comprador em Vendas". Usuário novo começa com "Só ver" em tudo. A lista
    de seções vem de `GET /api/users` (`sections`, `flags`); salvar em `POST/PATCH /api/users` com `permissions`.
  - A API aplica a regra em todo pedido (`SectionAuthorization` + `Permissions`): ler exige ver; alterar (inclusive
    pedir sugestão à IA) exige alterar. Continuam só de administrador: Configurações, contas conectadas, usuários,
    escrita no ERP (Olist) e excluir anúncios em massa. O front esconde do menu e barra a página sem acesso.
  - Os membros que já existiam ficaram com "Só ver" em tudo (antes toda alteração era só de administrador).
  - **Senha forte** em todo cadastro/troca: 8+ caracteres com maiúscula, minúscula, número e caractere especial
    (`User::PASSWORD_RULE`; senhas antigas continuam valendo até serem trocadas).
- **ERP** (só administradores, desde 08/12/2026): o ERP de onde o Lunna lê produtos, estoque e custo. A lista vem da
  API (`GET /api/erp`, `Erp::Providers`): **Olist ERP (Tiny)** pronto; **Bling** e **UpSeller** aparecem como "em breve"
  até ganharem integração própria (o Lunna é multi-conta; cada empresa conecta o seu). Cartão do Olist: situação
  (conectado, reconexão necessária, não conectado), quem conectou e quando, produtos no Lunna, última atualização e
  aviso quando o app do Olist não tem permissão de ler o Controle de Estoque (custo PEPS). Ações: Conectar/Reconectar
  (`POST /api/olist/authorize`; o retorno volta para `/configuracoes?aba=erp&olist=<resultado>`), Atualizar agora
  (`POST /api/olist/sync`) e Desconectar com confirmação (`DELETE /api/olist`; apaga só a conexão, os produtos lidos ficam).

## Regras
- Tudo é escopado por empresa (`Current.company`); só administradores alteram.
- Mudar os parâmetros de negócio recalcula as métricas (`Painel::ItemMetrics.refresh`).
- A chave da IA fica cifrada e nunca volta para o front (só os 4 últimos caracteres).
- `fixed_expenses_pct` (Despesas Operacionais padrão) tem campo em Empresa › Impostos e margem desde 11/11/2026; mês
  fechado com despesas lançadas em Financeiro › Incluir Despesas usa o percentual real do mês (ver financeiro.md).
- A conexão com o **Olist ERP** é feita na aba ERP (ou no botão "Reconectar ao Olist" da página Produtos, ou pela rake
  `olist:conectar[email]`). Para incluir outro ERP: entrada em `Erp::Providers::CATALOG` + conexão + leitura de
  produtos e custos.

## Arquivos
**Front (`lunna-web`)**
- `app/pages/configuracoes/index.vue`, `app/components/settings/` (`EmpresaTab`, `ContasTab`, `UsuariosTab`, `PermissionsEditor`, `ErpTab`), `app/lib/permissions.ts`, `app/middleware/permissions.global.ts`
- `app/composables/useSettings.ts`, `app/lib/settingsClient.ts`, `settingsTabs.ts`, `mlCallback.ts`

**API (`lunna-api`)**
- `app/controllers/company_controller.rb`, `ml_accounts_controller.rb`, `users_controller.rb`, `auth/ml_callbacks_controller.rb`
- Permissões: `app/models/permissions.rb`, `app/controllers/concerns/section_authorization.rb`, `User#allows?`
- ERP: `erp_controller.rb`, `app/services/erp/providers.rb`, `app/services/olist/connection_payload.rb`,
  `olist_controller.rb`, `auth/olist_callbacks_controller.rb`
- Modelos `company`, `ml_account`, `user`

## Pendências
- Integrações do Bling e do UpSeller (hoje "em breve" na aba ERP).

## Atenção: desconectar uma conta do Mercado Livre
- Hoje "Desconectar" apaga a conta e **todos os dados dela** no Lunna (vendas, anúncios, Ads, promoções, limites de
  promoção por anúncio e histórico). Reconectar baixa de novo os últimos 95 dias do ML, mas os limites por anúncio e o
  histórico se perdem. Pendência: trocar por pausar a conta, sem apagar dados.
- Reconectar no ambiente local exige um endereço https para o retorno do login (túnel temporário) cadastrado como URL
  de redirecionamento no DevCenter do ML.
