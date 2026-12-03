#!/usr/bin/env bash
# Deploy do Lunna (API + front) no servidor k3s, feito desta máquina por SSH.
#
#   VERSION=0.2.1 ./cd/prod/deploy.sh
#
# O que ele faz, nesta ordem (para em qualquer erro, antes de trocar o que está no ar):
#   1. confere: VERSION nova, arquivo de segredos presente, main dos dois repos enviada ao GitHub;
#   2. builda as imagens no próprio servidor a partir da branch main (git archive: vai só o
#      código commitado, sem .env nem .git) e importa no containerd do k3s, sem registry;
#   3. aplica os segredos de ~/.lunna_prod_secrets.env (nunca gera segredo novo se o cluster já tem);
#   4. faz um backup do banco e roda as migrações num Job;
#   5. troca API, worker e front, espera ficarem saudáveis e testa as URLs públicas;
#   6. marca a versão com a tag vVERSION nos dois repos (local).
#
# Padrões: servidor root@179.197.225.138, API api.lunnashop.com.br, front gestao.lunnashop.com.br,
# lunna-web ao lado deste repo (../lunna-web), imagens leandroalfonso75/lunna-api e lunna-web.
# Para outro ambiente: SSH=... API_HOST=... APP_HOST=... WEB_DIR=... REPO=... REF=...
# Passo a passo para quem não é técnico: cd/prod/DEPLOY.md.
set -euo pipefail

SSH="${SSH:-root@179.197.225.138}"
API_HOST="${API_HOST:-api.lunnashop.com.br}"
APP_HOST="${APP_HOST:-gestao.lunnashop.com.br}"
REPO="${REPO:-leandroalfonso75}"
REF="${REF:-main}"
VERSION="${VERSION:-}"
API_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
WEB_DIR="${WEB_DIR:-$API_DIR/../lunna-web}"
SECRETS_FILE="${SECRETS_FILE:-$HOME/.lunna_prod_secrets.env}"

remote() { ssh -o BatchMode=yes "$SSH" "$@"; }
fail() { echo "ERRO: $*" >&2; exit 1; }

[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "informe a versão, ex.: VERSION=0.2.1 ./cd/prod/deploy.sh (versão no ar: ./cd/prod/status.sh)"
JOB="lunna-api-migrate-${VERSION//./-}"

# Troca domínios, dono das imagens e versão; vários arquivos viram um só documento YAML.
render() {
  for file in "$@"; do
    sed -e "s/api\.lunnashop\.com\.br/$API_HOST/g" \
        -e "s/gestao\.lunnashop\.com\.br/$APP_HOST/g" \
        -e "s#leandroalfonso75/lunna-api:0\.1\.0#$REPO/lunna-api:$VERSION#g" \
        -e "s#leandroalfonso75/lunna-web:0\.1\.0#$REPO/lunna-web:$VERSION#g" \
        -e "s/lunna-api-migrate-0-1-0/$JOB/g" "$file"
    echo "---"
  done
}
apply() { render "$@" | remote kubectl apply -f -; }

echo "==> Conferências"
for dir in "$API_DIR" "$WEB_DIR"; do
  name="$(basename "$dir")"
  git -C "$dir" rev-parse --verify -q "$REF" >/dev/null || fail "$name não tem a branch $REF"
  if git -C "$dir" rev-parse --verify -q "refs/tags/v$VERSION" >/dev/null; then
    fail "$name já tem a tag v$VERSION: use uma versão nova"
  fi
  git -C "$dir" fetch -q origin "$REF" 2>/dev/null || echo "    aviso: não consegui buscar origin/$REF de $name"
  if [ "$(git -C "$dir" rev-parse "$REF")" != "$(git -C "$dir" rev-parse "origin/$REF" 2>/dev/null)" ]; then
    echo "    aviso: $name $REF difere de origin/$REF (envie com git push para o GitHub guardar o que vai ao ar)"
  fi
  echo "    $name $REF = $(git -C "$dir" log -1 --format='%h %s' "$REF")"
done
if remote "kubectl -n lunna get secret lunna-api-secrets" >/dev/null 2>&1; then
  [ -f "$SECRETS_FILE" ] || fail "$SECRETS_FILE não existe. Puxe os segredos de produção antes: ./cd/prod/secrets.sh pull"
else
  [ -f "$SECRETS_FILE" ] || fail "servidor sem segredos e sem $SECRETS_FILE: veja 'Servidor novo' em cd/prod/README.md"
fi

echo "==> Imagens $VERSION (build no servidor a partir de $REF + import no k3s)"
build() { # repo, imagem
  local rev; rev="$(git -C "$1" rev-parse --short "$REF")"
  git -C "$1" archive --format=tar "$REF" |
    remote "docker build -q --label org.opencontainers.image.revision=$rev -t $REPO/$2:$VERSION - >/dev/null &&
            docker save $REPO/$2:$VERSION | k3s ctr -n k8s.io images import - >/dev/null"
  echo "    $REPO/$2:$VERSION ($rev)"
}
build "$API_DIR" lunna-api
build "$WEB_DIR" lunna-web

echo "==> Segredos"
remote "kubectl -n lunna create secret generic lunna-api-secrets --from-env-file=/dev/stdin --dry-run=client -o yaml | kubectl apply -f -" < "$SECRETS_FILE"

echo "==> Backup do banco antes das migrações"
remote "kubectl -n lunna delete job backup-$JOB --ignore-not-found >/dev/null &&
        kubectl -n lunna create job backup-$JOB --from=cronjob/lunna-postgres-backup >/dev/null &&
        kubectl -n lunna wait --for=condition=complete --timeout=600s job/backup-$JOB" ||
  fail "backup falhou; nada foi trocado. Log: ssh $SSH kubectl -n lunna logs job/backup-$JOB"

echo "==> Migrações ($JOB)"
apply "$API_DIR/cd/prod/configmap.yml"
remote "kubectl -n lunna delete job $JOB --ignore-not-found"
apply "$API_DIR/cd/prod/job-migrate.yml"
if ! remote "kubectl -n lunna wait --for=condition=complete --timeout=600s job/$JOB"; then
  remote "kubectl -n lunna logs job/$JOB --tail=50" || true
  fail "migração falhou; API, worker e front continuam na versão anterior"
fi

echo "==> API e worker"
apply "$API_DIR/cd/prod/service.yml" "$API_DIR/cd/prod/deployment.yml" "$API_DIR/cd/prod/deployment-jobs.yml"
remote "kubectl -n lunna rollout status deployment/lunna-api --timeout=300s && kubectl -n lunna rollout status deployment/lunna-jobs --timeout=300s"
apply "$API_DIR/cd/prod/ingress.yml" "$API_DIR/cd/prod/cronjob-backup.yml"

echo "==> Front"
apply "$WEB_DIR/cd/prod/configmap.yml" "$WEB_DIR/cd/prod/service.yml" "$WEB_DIR/cd/prod/deployment.yml"
remote "kubectl -n lunna rollout status deployment/lunna-web --timeout=300s"
apply "$WEB_DIR/cd/prod/ingress.yml"

echo "==> Teste das URLs públicas"
for url in "https://$API_HOST/up" "https://$APP_HOST/"; do
  code="$(curl -sL -o /dev/null -w '%{http_code}' --max-time 20 "$url" || true)"
  echo "    $url -> $code"
  [ "$code" = "200" ] || fail "$url não respondeu 200. Para voltar: VERSION=<anterior> ./cd/prod/rollback.sh"
done

for dir in "$API_DIR" "$WEB_DIR"; do git -C "$dir" tag -a "v$VERSION" -m "Deploy $VERSION" "$REF"; done

echo "==> Pronto: versão $VERSION no ar (tag v$VERSION nos dois repos)"
remote "kubectl -n lunna get pods"
