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
  pelos dias do plano (7) no ciclo e preço escolhidos (`subscriptions.price` guarda o contratado).
- **Fechado** (422 e aviso na tela) enquanto o plano não tiver os dois preços.

## Situação da assinatura (`Subscription`)
- `trialing` (em teste até `trial_ends_at`), `active`, `past_due` (cobrança falhou; o Asaas tenta de novo e avisa; o
  acesso continua com aviso), `canceled` (sem novas cobranças; acesso até `access_until` = fim do período pago ou do
  teste, depois sem acesso), `courtesy` (sem cobrança: contas anteriores às assinaturas e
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

## Painel do Lunna › Inteligência artificial (desde 10/12/2026)
- **IA única do Lunna:** uma chave da OpenRouter (da Lunna, criptografada; a tela mostra só os 4 últimos caracteres, com
  "Remover chave") e três modelos: **texto** (padrão `anthropic/claude-sonnet-5`), **ler fotos** (vazio = o de texto) e
  **imagens** (padrão `google/gemini-3-pro-image`). Valem para todos os clientes, que não contratam IA nem OpenRouter.
- Ao salvar, `PATCH /api/admin/ai` confere cada modelo na OpenRouter (`GET /models`, sem custo): se existe, se lê imagens
  (fotos) e se gera imagens.
- **Todas as funções de IA** usam essa configuração (`Ai::Platform`): rascunho do Criar Produto, fotos e artes, conferência
  das fotos, títulos, ficha técnica, ordem das fotos, Perguntas, Reclamações, Curva ABC (títulos, ficha, modelo, descrição,
  fotos, checagem de capa) e plano de ação. Não há mais modelo fixo no código (o `google/gemini-2.5-flash`, retirado da
  OpenRouter, causava "A IA não respondeu agora (status 404)" no rascunho com fotos em 10/12/2026).
- **Custo por empresa:** cada chamada de texto/visão fica em `ai_usages` com o custo real (`usage.include`); fotos seguem em
  `catalog_image_generations` e `ml_generated_photos`. O Painel mostra chamadas e custo (US$) por empresa no mês atual e
  no anterior.
- **Alerta:** sem chave, chave recusada, sem créditos ou modelo fora da OpenRouter → o usuário vê "A IA está
  indisponível no momento; o administrador do Lunna foi avisado" e o Painel mostra o alerta (modelo e resposta da
  OpenRouter). Salvar a configuração limpa o alerta.
- Configurações › Empresa não tem mais a seção da OpenRouter; as colunas `companies.openrouter_api_key`, `ai_model` e
  `ai_image_model` ficam sem uso (não apagadas).
- **Na publicação:** a migração copia para a plataforma a chave da empresa do administrador do Lunna (a que já
  funcionava), para a IA não parar. Depois de publicar, confira em Painel do Lunna › Inteligência artificial (chave e
  modelos) e salve.

## Cancelar assinatura (página Assinatura, administradores da conta)
- `POST /api/subscription/cancel`: cancela no Asaas (`Billing::Cancel`) e marca `canceled`; o acesso segue até o fim do
  período pago (ou do teste); os dados ficam. A tela explica as consequências e pede confirmação. Reativar: cadastrar o
  cartão de novo (a 1ª cobrança é no fim do que já estava pago, ou hoje se já acabou).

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
- Pelo **Painel do Lunna** (detalhe do cliente › "Excluir conta do cliente"): `DELETE /api/admin/companies/:id`
  com a senha do administrador do Lunna e o nome exato da empresa (`Accounts::DeleteCompany.by_platform_admin`);
  `account_deletions` guarda quem excluiu (`deleted_by_email`, `deleted_by_platform`).
- Antes de apagar, cancela a cobrança no Asaas; se o Asaas não responder, não exclui.

## Cobrança pelo Asaas (só cartão de crédito, desde 08/12/2026)
- Teste grátis de **7 dias** (`plans.trial_days`). Preço mínimo do plano: **R$ 5,00** (o Asaas não cobra menos no cartão).
- **Assinatura › Pagamento** (só administrador da conta): formulário do cartão (nome, número, validade, CVV) e do
  titular (CPF/CNPJ, telefone, CEP e número do endereço, exigidos pelo Asaas). `POST /api/subscription/card` →
  `Billing::Subscribe`: na primeira vez cria o cliente e a assinatura no cartão (`MONTHLY`/`YEARLY`) com a **1ª cobrança
  no fim do teste** (teste vencido ou assinatura cancelada voltando: cobra **hoje**); depois só troca o cartão
  (`PUT /subscriptions/{id}/creditCard`). O cartão vai direto ao Asaas: o Lunna guarda só bandeira e 4 últimos dígitos;
  os campos de cartão ficam fora dos logs (`filter_parameters`).
- Situação: `Billing::ApplyPayment` (paga → ativa até o próximo vencimento; recusada/vencida → "pagamento em atraso" se
  já pagou antes, senão segue em teste e, vencido, sem acesso; estorno → atraso). Vem dos avisos do Asaas
  (`POST /webhooks/asaas`, header `asaas-access-token` = `ASAAS_WEBHOOK_TOKEN`, cada evento uma vez em `billing_events`,
  sempre 200) e da releitura `Billing::Sync` (abrir a página Assinatura, botão "Atualizar situação").
- Cancelam a cobrança no Asaas (`Billing::Cancel`): **excluir conta** (se o Asaas falhar, a conta não é excluída) e o
  administrador do Lunna marcando **cancelada** ou **cortesia**.
- Testado no sandbox (08/12/2026) pelo próprio código: cadastrar cartão (cobrança pendente no fim do teste), trocar
  cartão, cobrar na hora com teste vencido e excluir conta cancelando a assinatura. No sandbox, cartão "recusado" passa no
  cadastro e só falha na cobrança.

### Variáveis
- `ASAAS_API_KEY` (no `.env` com **aspas simples**: a chave começa com `$`), `ASAAS_ENV` (`production` = api.asaas.com;
  vazio = sandbox), `ASAAS_WEBHOOK_TOKEN` (texto longo aleatório, também cadastrado no webhook do Asaas).

### Para ligar em produção
1. Conta Asaas de produção aprovada; gerar a chave de API de produção.
2. Segredos: `ASAAS_API_KEY` (produção), `ASAAS_ENV=production`, `ASAAS_WEBHOOK_TOKEN` (`./cd/prod/secrets.sh`).
3. No Asaas (Integrações › Webhooks): URL `https://api.lunnashop.com.br/webhooks/asaas`, token = `ASAAS_WEBHOOK_TOKEN`,
   eventos de cobranças e de assinaturas, fila ativa.
4. Painel do Lunna: preços do plano (mínimo R$ 5,00).

## Arquivos
**API:** `app/models/plan.rb`, `subscription.rb`, `document_number.rb`, `company.rb` (`access?`),
`app/controllers/concerns/subscription_gate.rb`, `auth/registrations_controller.rb`, `auth/plans_controller.rb`,
`subscription_controller.rb`, `admin/*`, `concerns/payloads.rb` (`subscription_payload`, `plan_payload`,
`admin_company_payload`), `lib/tasks/platform.rake`, migração `20261208170000_create_plans_and_subscriptions`.
**API (cobrança):** `app/services/asaas/client.rb`, `app/services/billing/*` (`subscribe`, `apply_payment`, `sync`,
`cancel`), `app/controllers/webhooks/asaas_controller.rb`, `subscription_controller.rb` (`card`, `refresh`), modelo
`billing_event`, migração `20261208210000_add_asaas_billing`.
**Front:** `app/pages/cadastro.vue`, `assinatura.vue`, `components/billing/CardForm.vue`, `admin/index.vue`, `components/admin/*`,
`components/shell/SubscriptionNotice.vue`, `lib/subscription.ts`, `lib/adminClient.ts`,
`middleware/subscription.global.ts`, `components/shell/navigation.ts` (`accountItems`).
