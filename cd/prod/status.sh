#!/usr/bin/env bash
# Mostra o que está no ar em produção: versão das imagens, pods, últimas tags de deploy e
# se as URLs públicas respondem. Só lê; não muda nada.
#
#   ./cd/prod/status.sh
set -euo pipefail

SSH="${SSH:-root@179.197.225.138}"
API_HOST="${API_HOST:-api.lunnashop.com.br}"
APP_HOST="${APP_HOST:-gestao.lunnashop.com.br}"
API_DIR="$(cd "$(dirname "$0")/../.." && pwd)"

echo "==> Imagens no ar"
ssh -o BatchMode=yes "$SSH" "kubectl -n lunna get deploy -o custom-columns=SERVICO:.metadata.name,IMAGEM:.spec.template.spec.containers[0].image,PRONTOS:.status.readyReplicas"
echo "==> Pods"
ssh -o BatchMode=yes "$SSH" "kubectl -n lunna get pods"
echo "==> Últimos deploys feitos desta máquina (tags)"
git -C "$API_DIR" tag -l 'v*' --sort=-v:refname | head -5
echo "==> URLs públicas"
for url in "https://$API_HOST/up" "https://$APP_HOST/"; do
  echo "    $url -> $(curl -sL -o /dev/null -w '%{http_code}' --max-time 20 "$url" || echo falhou)"
done
