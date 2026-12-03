#!/usr/bin/env bash
# Volta API, worker e front para uma versão anterior que já esteve no ar (a imagem continua
# no servidor). Não desfaz migrações: se a versão nova mudou o banco de um jeito que a antiga
# não entende, o rollback não resolve; nesse caso, corrija para a frente com uma versão nova.
#
#   VERSION=0.2.0 ./cd/prod/rollback.sh
set -euo pipefail

SSH="${SSH:-root@179.197.225.138}"
REPO="${REPO:-leandroalfonso75}"
VERSION="${VERSION:-}"
remote() { ssh -o BatchMode=yes "$SSH" "$@"; }

[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Informe a versão: VERSION=0.2.0 ./cd/prod/rollback.sh" >&2; exit 1; }

for image in lunna-api lunna-web; do
  remote "k3s crictl images | grep -q '$REPO/$image *$VERSION'" ||
    { echo "A imagem $REPO/$image:$VERSION não está no servidor." >&2; exit 1; }
done

echo "==> Voltando para $VERSION"
remote "kubectl -n lunna set image deployment/lunna-api lunna-api=$REPO/lunna-api:$VERSION &&
        kubectl -n lunna set image deployment/lunna-jobs lunna-jobs=$REPO/lunna-api:$VERSION &&
        kubectl -n lunna set image deployment/lunna-web lunna-web=$REPO/lunna-web:$VERSION &&
        kubectl -n lunna rollout status deployment/lunna-api --timeout=300s &&
        kubectl -n lunna rollout status deployment/lunna-jobs --timeout=300s &&
        kubectl -n lunna rollout status deployment/lunna-web --timeout=300s"
"$(dirname "$0")/status.sh"
