# Como colocar uma versão nova do Lunna no ar

Guia para quem não é técnico. O deploy é feito **desta máquina** (o PC onde estão as pastas
`workspace/lunna-api` e `workspace/lunna-web`). Na prática, basta pedir ao Claude
"sobe em produção": ele segue este roteiro, para e explica se algo der errado. Os comandos
abaixo são o que ele roda, para você acompanhar ou rodar por conta própria.

## O caminho de uma funcionalidade, do começo ao ar

```
branch feature/...  ->  testes verdes  ->  merge na main  ->  deploy (versão nova)  ->  conferir no ar
```

1. **Branch.** Toda funcionalidade nova começa numa branch `feature/<nome>` nos repositórios que
   ela toca, dentro das pastas `lunna-api` e `lunna-web` de sempre. Nunca se cria outra pasta
   ou cópia do projeto.
2. **Desenvolvimento e testes.** O Claude escreve testes e código na branch. Antes de juntar na
   main, todos os testes dos dois projetos precisam passar.
3. **Merge na main.** Com tudo verde e você de acordo, a branch é juntada na `main`. A `main` é
   sempre o que vai ao ar: o deploy usa só o que está commitado nela.
4. **Deploy.** Escolhe-se um número de versão novo e roda-se o script (abaixo).
5. **Conferir.** Abrir https://gestao.lunnashop.com.br e olhar a tela que mudou.

## Antes do primeiro deploy nesta máquina (uma vez só)

- Docker Desktop aberto.
- Acesso SSH ao servidor por chave: `ssh root@179.197.225.138 hostname` responde sem pedir senha.
- Arquivo de segredos `~/.lunna_prod_secrets.env`. Se não existir, puxe do servidor:
  `./cd/prod/secrets.sh pull`. **Nunca rode o deploy sem ele**: o script se recusa, porque
  segredos novos trocariam a senha do banco e as chaves que protegem os tokens das contas.

## O deploy, passo a passo

Na pasta `lunna-api`:

1. **Ver o que está no ar** (só lê, não muda nada):
   ```bash
   ./cd/prod/status.sh
   ```
2. **Escolher a versão.** Some 1 ao último número da última versão, sempre (`0.11.2 -> 0.11.3`), também
   para funcionalidade nova (decisão do dono em 17/12/2026). Cada versão só pode ser usada uma vez.
3. **Rodar:**
   ```bash
   VERSION=0.2.1 ./cd/prod/deploy.sh
   ```
   Leva de 5 a 15 minutos. Ele confere tudo, builda as imagens no servidor a partir da `main`,
   faz **backup do banco**, roda as migrações e só então troca API, worker e front. No fim testa
   os endereços públicos e marca a versão (tag `v0.2.1`) nos dois repositórios.
4. **Conferir no navegador** a tela que mudou.

Se aparecer `ERRO:`, o script parou ali. Até a etapa "Migrações", nada do que está no ar foi
trocado: a versão anterior continua funcionando. Mande a mensagem de erro ao Claude.

## Voltar para a versão anterior (rollback)

```bash
VERSION=0.2.0 ./cd/prod/rollback.sh
```

Volta API, worker e front para a versão informada em cerca de 1 minuto (a imagem antiga fica
no servidor). Não desfaz mudanças no banco; se o problema for de banco, a saída é corrigir e
subir uma versão nova. As versões de antes de dezembro de 2026 têm outro nome de imagem:
`REPO=vinnialfonso VERSION=0.1.2 ./cd/prod/rollback.sh`.

## Segredos (chaves e senhas)

Ficam no servidor (Secret `lunna-api-secrets`) e numa cópia nesta máquina
(`~/.lunna_prod_secrets.env`, só o seu usuário lê). Guarde uma cópia desse arquivo num cofre de
senhas: sem as chaves `ACTIVE_RECORD_ENCRYPTION_*` todas as empresas precisariam reconectar.

```bash
./cd/prod/secrets.sh list                 # nomes no servidor e no arquivo (nunca os valores)
./cd/prod/secrets.sh add NOME_DA_CHAVE    # leva do .env local (já testado aqui) para produção
./cd/prod/secrets.sh pull                 # traz do servidor para o arquivo local
```

Quando uma funcionalidade nova precisar de uma chave nova: ela é testada primeiro no `.env`
local; funcionando aqui, vai para produção com `secrets.sh add` antes do deploy.

## IA do Lunna (OpenRouter), desde 10/12/2026

A chave da OpenRouter e os modelos **não** são segredo de servidor: ficam no banco (criptografados) e são editados no
**Painel do Lunna › Inteligência artificial**. Na primeira publicação com essa mudança, a migração copia a chave da
empresa do administrador do Lunna. Depois de publicar: abra o Painel › Inteligência artificial, confira a chave (4
últimos caracteres) e os modelos e clique em Salvar (o Lunna confere os modelos na OpenRouter).

## URLs de retorno dos apps (Olist e Mercado Livre)

- **Olist:** o app "Lunna" (ERP do Olist › Configurações › Aplicativos API) tem um único campo de
  URL de retorno. Desde 02/12/2026 ele aponta para produção:
  `https://api.lunnashop.com.br/auth/olist/callback`. O mesmo app (mesmo Client ID) serve o local e a
  produção. A conexão local que já existe continua funcionando (a renovação do token não usa essa
  URL), mas **conectar o Olist de novo no ambiente local** exige trocar a URL do app para
  `http://localhost:3100/auth/olist/callback` e, depois, voltar para a de produção.
- **Mercado Livre:** a URL de retorno `https://api.lunnashop.com.br/auth/ml/callback` está no app do
  DevCenter desde setembro de 2026.
