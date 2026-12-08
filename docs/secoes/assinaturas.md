# Assinaturas, Criar conta e Painel do Lunna (desde 08/12/2026)

O Lunna é vendido por assinatura. Plano **único, sem limites** (uso, dados, usuários), cobrado **mensal ou anual**
recorrente. Pagamento online pelo **Asaas** na etapa 4 (ainda não feita): por ora há só teste grátis, cortesia e o
controle manual pelo painel.

## Criar conta (`/cadastro`, link na tela de login)
- Campos: nome da empresa, **CPF ou CNPJ** (dígitos verificadores; um documento = uma conta), **telefone** com DDD,
  nome, e-mail, **senha forte** e **confirmar senha** (iguais nos dois campos; a API confere `password_confirmation`;
  colar e arrastar texto são bloqueados nos dois campos) e a escolha **mensal ou anual** (preços e economia do anual
  vêm de `GET /auth/plan`).
- Cria empresa + **usuário principal** (`companies.owner_user_id`, administrador da conta) + assinatura **em teste**
  pelos dias do plano (14) no ciclo e preço escolhidos (`subscriptions.price` guarda o contratado).
- **Fechado** (422 e aviso na tela) enquanto o plano não tiver os dois preços.

## Situação da assinatura (`Subscription`)
- `trialing` (em teste até `trial_ends_at`), `active`, `past_due` (cobrança falhou; o Asaas tenta de novo e avisa; o
  acesso continua com aviso), `canceled` (sem acesso), `courtesy` (sem cobrança: contas anteriores às assinaturas e
  liberadas pelo administrador do Lunna).
- **Sem acesso** (teste vencido, cancelada ou `companies.blocked_at`): a API responde **402** `assinatura_inativa`
  (`SubscriptionGate`) e o front leva para **/assinatura**. Liberados: `me`, sair, `GET /api/subscription` e o painel
  do Lunna. Nada é apagado.
- Faixa no topo: teste acabando ("faltam N dias") ou pagamento em atraso (`SubscriptionNotice.vue`).
- Página **Assinatura** (menu Conta, administradores da conta): situação, ciclo, valor, fim do teste/próxima cobrança.

## Painel do Lunna (`/admin`, só `users.platform_admin`)
- Liberar: `bin/rails "platform:admin[email]"` (tirar: `platform:remove_admin`).
- **Clientes:** lista com CPF/CNPJ, telefone, usuário principal (nome e e-mail), nº de usuários, situação, ciclo e preço;
  busca por empresa, nome, e-mail ou documento; filtro por situação; resumo por situação.
- **Detalhe:** editar dados do cliente; situação e ciclo da assinatura, fim do teste (estender), observações internas;
  **bloquear/desbloquear** com motivo (o cliente vê); **nova senha do usuário principal** (senha forte; derruba as
  sessões dele). Senhas nunca são mostradas: só o digest fica no banco.
- **Plano e preços:** mensal, anual e dias de teste. Preço novo vale para as próximas assinaturas.
- Exceção consciente à regra "tudo escopado por `Current.company`" (ver DECISOES §12): o painel vê os **clientes**,
  nunca os dados de negócio deles.

## Excluir conta (página Conta › Assinatura e fim de Configurações › Empresa)
- Só o **usuário principal** (`companies.owner_user_id`) exclui; os demais administradores veem o aviso. A conta da
  administração do Lunna (com algum `platform_admin`) não pode ser excluída por aqui (`company.deletable`).
- A tela lista as consequências (todos os dados apagados para sempre, todos os usuários perdem o acesso, conexões
  desfeitas, nada é apagado no Mercado Livre nem no ERP, rotinas param, assinatura encerrada sem reembolso automático,
  voltar = conta nova do zero) e pede **"entendo"**, o **nome exato da empresa** e a **senha** do usuário principal.
- `DELETE /api/company {password, confirm_name}` → `Accounts::DeleteCompany`: apaga primeiro as tabelas sem cascata
  (`ml_catalog_checks`, `ml_ad_decisions`, `catalog_image_generations`) e depois a empresa (o resto cai em cascata).
  Fica só `account_deletions` (nome, documento, e-mail do usuário principal, situação, nº de usuários, data). Testado
  com o banco local inteiro: ~10 s. Depois a pessoa sai e vê "Sua conta e todos os dados dela foram excluídos".
- Etapa 4: ao excluir, cancelar também a assinatura no Asaas.

## Etapa 4 (pendente): cobrança pelo Asaas
Campos reservados em `subscriptions` (`provider`, `provider_customer_id`, `provider_subscription_id`,
`current_period_ends_at`). Falta: criar cliente e assinatura no Asaas (cartão, mensal/anual, primeira cobrança no fim do
teste), webhook de pagamentos (ativa, marca atraso, cancela) e a tela de pagamento em /assinatura. Requer conta Asaas
(sandbox para testar) e `ASAAS_API_KEY` no `.env`.

## Arquivos
**API:** `app/models/plan.rb`, `subscription.rb`, `document_number.rb`, `company.rb` (`access?`),
`app/controllers/concerns/subscription_gate.rb`, `auth/registrations_controller.rb`, `auth/plans_controller.rb`,
`subscription_controller.rb`, `admin/*`, `concerns/payloads.rb` (`subscription_payload`, `plan_payload`,
`admin_company_payload`), `lib/tasks/platform.rake`, migração `20261208170000_create_plans_and_subscriptions`.
**Front:** `app/pages/cadastro.vue`, `assinatura.vue`, `admin/index.vue`, `components/admin/*`,
`components/shell/SubscriptionNotice.vue`, `lib/subscription.ts`, `lib/adminClient.ts`,
`middleware/subscription.global.ts`, `components/shell/navigation.ts` (`accountItems`).
