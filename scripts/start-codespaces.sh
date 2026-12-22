#!/usr/bin/env bash
# Start a private development stack; never creates cloud resources or publishes ports publicly.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ ${CODESPACES:-false} == true ]] || { echo 'Run inside your GitHub Codespace only.' >&2; exit 1; }
command -v docker >/dev/null
# Keep existing credentials and data. The token for GitHub must come from a Codespaces secret.
if [[ ! -e .env ]]; then
  (umask 077; python3 - <<'PY'
import secrets
from pathlib import Path
with Path('.env').open('x') as f:
    f.write('DEV_ADMIN_API_TOKEN='+secrets.token_urlsafe(32)+'\n')
    f.write('GRAFANA_ADMIN_PASSWORD='+secrets.token_urlsafe(24)+'\n')
PY
  )
fi
chmod 600 .env
export GITHUB_API_TOKEN="${STACKFLOW_GITHUB_API_TOKEN:-${GITHUB_API_TOKEN:-}}"
for _ in {1..30}; do if docker info >/dev/null 2>&1; then break; fi; sleep 2; done
docker info >/dev/null
if [[ ${STACKFLOW_CODESPACES_HOST_NETWORK:-false} == true ]]; then
  compose=(docker compose -f compose.yaml -f compose.codespaces.yaml)
else
  compose=(docker compose)
fi
"${compose[@]}" --profile monitoring up -d --build
"${compose[@]}" ps
for port in 5173 8000 8001 9090 3000; do
  case "$port" in
    5173) path=/;; 8000) path=/health/ready;; 8001) path=/health;; 9090) path=/-/ready;; 3000) path=/api/health;;
  esac
  ok=false
  for _ in {1..60}; do if curl -fsS "http://127.0.0.1:$port$path" >/dev/null 2>&1; then ok=true; break; fi; sleep 2; done
  if [[ $ok != true ]]; then echo "Service port $port did not become ready; inspect Docker logs. See docs/CODESPACES_NETWORK_WORKAROUND.md for the opt-in host network override." >&2; exit 1; fi
  echo "Service $port reachable"
done
echo 'StackFlow is running. In PORTS, verify visibility Private. Open 5173; read the local DEV_ADMIN_API_TOKEN privately from .env. Never share credentials.'
if [[ -z $GITHUB_API_TOKEN ]]; then echo 'Live dispatch not configured. Add the repository-scoped STACKFLOW_GITHUB_API_TOKEN Codespaces secret and restart the stack.'; fi
