#!/usr/bin/env bash
# Segredos de produção (Secret lunna-api-secrets) x arquivo local ~/.lunna_prod_secrets.env (0600).
# Nunca imprime valores, só os nomes.
#
#   ./cd/prod/secrets.sh list          nomes no servidor e no arquivo local, e o que falta em cada um
#   ./cd/prod/secrets.sh pull          copia os segredos do servidor para o arquivo local (guarda cópia do anterior)
#   ./cd/prod/secrets.sh add NOME...   copia NOME do .env local (já testado no local) para o arquivo e envia ao servidor
#   ./cd/prod/secrets.sh push          envia o arquivo local ao servidor (vale no próximo deploy ou restart)
set -euo pipefail

SSH="${SSH:-root@179.197.225.138}"
SECRETS_FILE="${SECRETS_FILE:-$HOME/.lunna_prod_secrets.env}"
API_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
remote() { ssh -o BatchMode=yes "$SSH" "$@"; }
names_remote() {
  remote 'kubectl -n lunna get secret lunna-api-secrets -o go-template="{{range \$k,\$v := .data}}{{\$k}}{{\"\n\"}}{{end}}"'
}
names_local() { [ -f "$SECRETS_FILE" ] && cut -d= -f1 "$SECRETS_FILE" | sort -u; }
backup() { [ -f "$SECRETS_FILE" ] && cp -p "$SECRETS_FILE" "$SECRETS_FILE.bak-$(date +%Y%m%d%H%M%S)"; true; }
push() {
  remote "kubectl -n lunna create secret generic lunna-api-secrets --from-env-file=/dev/stdin --dry-run=client -o yaml | kubectl apply -f -" < "$SECRETS_FILE"
}

umask 077
case "${1:-list}" in
  list)
    echo "Servidor:"; names_remote | sed 's/^/  /'
    echo "Arquivo local ($SECRETS_FILE):"; names_local | sed 's/^/  /' || echo "  (não existe)"
    echo "Só no servidor (rode pull):"; comm -23 <(names_remote | sort) <(names_local || true) | sed 's/^/  /'
    echo "Só no arquivo (rode push):"; comm -13 <(names_remote | sort) <(names_local || true) | sed 's/^/  /'
    ;;
  pull)
    backup
    remote 'kubectl -n lunna get secret lunna-api-secrets -o go-template="{{range \$k,\$v := .data}}{{\$k}}={{\$v | base64decode}}{{\"\n\"}}{{end}}"' > "$SECRETS_FILE.tmp"
    mv "$SECRETS_FILE.tmp" "$SECRETS_FILE"; chmod 600 "$SECRETS_FILE"
    echo "Copiados para $SECRETS_FILE:"; names_local | sed 's/^/  /'
    ;;
  add)
    shift; [ $# -gt 0 ] || { echo "Informe os nomes: ./cd/prod/secrets.sh add NOME1 NOME2" >&2; exit 1; }
    [ -f "$SECRETS_FILE" ] || { echo "Rode antes: ./cd/prod/secrets.sh pull" >&2; exit 1; }
    backup
    for name in "$@"; do
      line="$(grep -E "^$name=" "$API_DIR/.env" | tail -1 | tr -d '\r')" || true
      [ -n "${line#*=}" ] || { echo "$name não está preenchido no .env local" >&2; exit 1; }
      grep -vE "^$name=" "$SECRETS_FILE" > "$SECRETS_FILE.tmp" || true
      echo "$line" >> "$SECRETS_FILE.tmp"; mv "$SECRETS_FILE.tmp" "$SECRETS_FILE"; chmod 600 "$SECRETS_FILE"
      echo "  $name copiado do .env local"
    done
    push
    ;;
  push) push ;;
  *) sed -n '2,9p' "$0"; exit 1 ;;
esac
