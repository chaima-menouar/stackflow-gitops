#!/usr/bin/env bash
# Run only in an isolated environment with free localhost ports.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEV_ADMIN_API_TOKEN="$(python3 -c 'import secrets; print(secrets.token_urlsafe(32))')"
export GRAFANA_ADMIN_PASSWORD="$(python3 -c 'import secrets; print(secrets.token_urlsafe(24))')"
export GITHUB_API_TOKEN=''
export COMPOSE_PROJECT_NAME="stackflow-recipe-${GITHUB_RUN_ID:-$$}"
# Never remove any existing stack's volumes; this project name is isolated.
cleanup() { docker compose --profile monitoring down -v --remove-orphans; }
trap cleanup EXIT
wait_http() {
  local url=$1
  for _ in {1..90}; do if curl -fsS "$url" >/dev/null 2>&1; then return; fi; sleep 2; done
  echo "Timed out: $url" >&2; return 1
}
docker compose --profile monitoring up -d --build
wait_http http://127.0.0.1:5173
wait_http http://127.0.0.1:8001/health
wait_http http://127.0.0.1:8000/health/ready
wait_http http://127.0.0.1:9090/-/ready
wait_http http://127.0.0.1:3000/api/health
python3 - <<'PY'
import json, os, urllib.request, urllib.error
BASE='http://127.0.0.1:5173'
auth={'Authorization':'Bearer '+os.environ['DEV_ADMIN_API_TOKEN']}
def request(path, data=None, headers=None, status=200):
    h={'Content-Type':'application/json',**(headers or {})}
    req=urllib.request.Request(BASE+path, data=json.dumps(data).encode() if data is not None else None, headers=h)
    try:
        with urllib.request.urlopen(req, timeout=10) as r:
            assert r.status == status, (r.status, status)
            return json.load(r)
    except urllib.error.HTTPError as e:
        assert e.code == status, (e.code,status); return json.load(e)
request('/api/projects',status=401)
p=request('/api/projects',{'repository':'chaima-menouar/stackflow-gitops'},auth,201)
request('/api/projects',{'repository':'chaima-menouar/stackflow-gitops'},auth,409)
request('/api/projects',{'repository':'untrusted/repository'},auth,403)
url='/api/projects/'+p['id']+'/deployments'
headers={**auth,'Idempotency-Key':'compose-test-0001'}
request(url,{'commit_sha':'a'*40,'environment':'production'},headers,403)
request(url,{'commit_sha':'a'*40},headers,503)
assert request('/api/deployments',headers=auth)==[]
assert request('/api/projects',headers=auth)[0]['id']==p['id']
print('PASS: real frontend proxy, PostgreSQL writes, authorization, deploy guard')
PY
docker compose restart api
wait_http http://127.0.0.1:8001/health
curl -fsS -H "Authorization: Bearer $DEV_ADMIN_API_TOKEN" http://127.0.0.1:8001/api/projects | python3 -c 'import json,sys; assert json.load(sys.stdin)[0]["repository"]=="chaima-menouar/stackflow-gitops"'
for _ in {1..20}; do
  if curl -fsSG --data-urlencode 'query=up{job=~"stackflow-.*"}' http://127.0.0.1:9090/api/v1/query | python3 -c 'import json,sys; r=json.load(sys.stdin)["data"]["result"]; assert len(r)==2 and all(x["value"][1]=="1" for x in r)'; then break; fi
  sleep 5
done
curl -fsSG --data-urlencode 'query=up{job=~"stackflow-.*"}' http://127.0.0.1:9090/api/v1/query | python3 -c 'import json,sys; r=json.load(sys.stdin)["data"]["result"]; assert len(r)==2 and all(x["value"][1]=="1" for x in r)'
curl -fsS -u "admin:$GRAFANA_ADMIN_PASSWORD" http://127.0.0.1:3000/api/dashboards/uid/stackflow-overview | python3 -c 'import sys,json; assert len(json.load(sys.stdin)["dashboard"]["panels"])==4'
echo 'PASS: persistent project, two real Prometheus scrape targets UP, Grafana dashboard provisioned'
