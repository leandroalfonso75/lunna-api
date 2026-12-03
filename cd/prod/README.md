# cd/prod — deploy do Lunna em produção (Kubernetes)

Mesmo padrão do timeia/pipefill: ingress-nginx, cert-manager com o ClusterIssuer
`letsencrypt-prod`, storage `local-path` e manifests planos aplicados com `kubectl apply`.

| Item | Produção |
|---|---|
| Servidor | `root@179.197.225.138`, k3s single-node |
| Front | https://gestao.lunnashop.com.br |
| API | https://api.lunnashop.com.br (saúde em `/up`) |
| Namespace | `lunna` |
| Segredos | `~/.lunna_prod_secrets.env` na máquina de quem faz o deploy (0600) |

| Recurso | Arquivo | Repo |
|---|---|---|
| Namespace `lunna` | `namespace.yml` (idêntico nos dois repos) | lunna-api / lunna-web |
| Emissor de certificados | `cluster-issuer.yml` (uma vez por cluster) | lunna-api |
| Postgres 16 (StatefulSet, 20Gi `local-path`) | `postgres-statefulset.yml`, `postgres-service.yml` | lunna-api |
| Backup diário (`pg_dump`, 30 dias) | `cronjob-backup.yml` | lunna-api |
| Migrações (um Job por versão) | `job-migrate.yml` | lunna-api |
| API (Puma, 2 réplicas) | `deployment.yml`, `service.yml`, `ingress.yml` | lunna-api |
| Worker Solid Queue (sync a cada 5 min) | `deployment-jobs.yml` | lunna-api |
| Front Nuxt | `lunna-web/cd/prod/*.yml` | lunna-web |

## Deploy

Passo a passo em linguagem simples: [`DEPLOY.md`](DEPLOY.md). Resumo técnico:

```bash
./cd/prod/status.sh                    # o que está no ar (só lê)
VERSION=0.2.1 ./cd/prod/deploy.sh      # deploy da branch main dos dois repos
VERSION=0.2.0 ./cd/prod/rollback.sh    # volta as imagens (não desfaz migrações)
./cd/prod/secrets.sh list|pull|add|push
```

O [`deploy.sh`](deploy.sh) roda desta máquina, com o lunna-web ao lado (`../lunna-web`) e SSH
por chave. Ele manda `git archive main` de cada repo ao servidor, builda lá com Docker as imagens
`leandroalfonso75/lunna-api` e `leandroalfonso75/lunna-web` e importa no containerd do k3s, sem
registry. Depois aplica o Secret, faz um backup (Job a partir do CronJob), roda o Job de migração
e só com ele completo troca API, worker e front. Termina testando `https://api…/up` e o front e
cria a tag `vVERSION` nos dois repos. Recusa versão já usada (tag existente) e recusa rodar sem
`~/.lunna_prod_secrets.env` quando o cluster já tem segredos (gerar de novo quebraria o banco e as
chaves de criptografia).

Os manifests mantêm `imagePullSecrets: dockerhub` e `imagePullPolicy: IfNotPresent`: com a imagem
importada no nó, o k8s não puxa nada. Para usar o Docker Hub, faça `docker login` e `docker push`
no servidor e crie o Secret `dockerhub` no namespace. Até 0.1.2 (setembro de 2026) as imagens
se chamavam `vinnialfonso/...` e eram buildadas no PC.

### Segredos

`~/.lunna_prod_secrets.env` (0600) é a cópia local do Secret `lunna-api-secrets`. Puxe com
`secrets.sh pull` numa máquina nova. **Guarde esse arquivo num cofre.** As chaves
`ACTIVE_RECORD_ENCRYPTION_*` criptografam os tokens do Mercado Livre, do Olist e as chaves da
OpenRouter no banco; perdê-las obriga todas as empresas a reconectar. Chave nova: testar no
`.env` local e levar com `secrets.sh add NOME`.

No DevCenter do Mercado Livre, a Redirect URI é `https://api.lunnashop.com.br/auth/ml/callback`,
com permissões de leitura e escrita e `offline_access`. No Olist, a URL de retorno é
`https://api.lunnashop.com.br/auth/olist/callback`.

## Servidor novo (feito uma vez em 2026-09-25)

```bash
# k3s estável sem o Traefik (o padrão aqui é ingress-nginx)
curl -sfL https://get.k3s.io | INSTALL_K3S_CHANNEL=stable \
  INSTALL_K3S_EXEC="server --disable traefik --write-kubeconfig-mode 600" sh -

kubectl apply -f https://raw.githubusercontent.com/kubernetes/ingress-nginx/controller-v1.15.1/deploy/static/provider/cloud/deploy.yaml
kubectl apply -f https://github.com/cert-manager/cert-manager/releases/download/v1.21.2/cert-manager.yaml
kubectl apply -f cd/prod/cluster-issuer.yml   # depois que o cert-manager estiver no ar

# Docker para buildar as imagens no servidor (instalado em 2026-12-02, versão 29). Com o
# ip_forward já ligado pelo k3s, o Docker não muda a política FORWARD e não afeta os pods.
# Guia oficial: https://docs.docker.com/engine/install/ubuntu/ (docker-ce + buildx)
```

Primeiro deploy num servidor vazio (o `deploy.sh` não cria banco nem segredos):

```bash
# nesta máquina: gerar ~/.lunna_prod_secrets.env (0600) com DATABASE_PASSWORD, DATABASE_URL
# (postgres://lunna_api:<senha>@lunna-postgres:5432/lunna_api_production), SECRET_KEY_BASE
# (openssl rand -hex 64), ACTIVE_RECORD_ENCRYPTION_{PRIMARY_KEY,DETERMINISTIC_KEY,KEY_DERIVATION_SALT}
# (openssl rand -base64 32), ML_CLIENT_ID/SECRET e OLIST_CLIENT_ID/SECRET
ssh root@SERVIDOR kubectl apply -f - < cd/prod/namespace.yml
./cd/prod/secrets.sh push
cat cd/prod/postgres-statefulset.yml cd/prod/postgres-service.yml | ssh root@SERVIDOR kubectl apply -f -
VERSION=0.1.0 ./cd/prod/deploy.sh
```

- O k3s já traz o provisionador `local-path` (StorageClass padrão) e um load balancer que
  publica o ingress-nginx nas portas 80 e 443 do servidor.
- As portas 6443 (API do Kubernetes) e 10250 (kubelet) ficam bloqueadas na interface pública
  pelo serviço systemd `k3s-public-lockdown` (regras iptables e ip6tables em `eth0`). O acesso
  ao cluster é por SSH e `kubectl` no próprio servidor.
- DNS: `gestao` e `api` em `lunnashop.com.br` apontam direto para o IP, o que permite a
  validação HTTP do Let's Encrypt.

## Operação

```bash
ssh root@179.197.225.138
kubectl -n lunna get pods,ingress,certificate
kubectl -n lunna logs deploy/lunna-api -f          # ou deploy/lunna-jobs
kubectl -n lunna exec -it deploy/lunna-api -- bin/rails console
kubectl -n lunna create job --from=cronjob/lunna-postgres-backup backup-manual
```

- Rodadas de sincronização por conta: tela Configurações › Contas (`GET /api/sync/runs`).
- Job de migração com falha: o script mostra o log e para antes de trocar API, worker e front.
  Corrija, gere nova versão e rode de novo.
