#!/usr/bin/env bash
# Run only against approved main; triggers a real CI build/proposal, not cluster deployment.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${GITHUB_API_TOKEN:?Server-side Actions credential required}"
export DEV_ADMIN_API_TOKEN=$(python3 -c 'import secrets;print(secrets.token_urlsafe(32))')
LAB=$(mktemp -d)
export DATABASE_URL="sqlite:///$LAB/stackflow.sqlite"
python3 -m venv "$LAB/venv"
"$LAB/venv/bin/pip" install -q -r services/platform/backend/requirements-dev.txt
cd services/platform/backend
"$LAB/venv/bin/python" -m uvicorn app.main:app --host 127.0.0.1 --port 18101 &
PID=$!
trap 'kill "$PID" 2>/dev/null || true; rm -rf "$LAB"' EXIT
for _ in {1..20}; do if curl -fsS http://127.0.0.1:18101/health >/dev/null 2>&1; then break; fi; sleep 1; done
"$LAB/venv/bin/python" - <<'PY'
import os,subprocess,time,uuid,httpx
repo='chaima-menouar/stackflow-gitops'
sha=subprocess.check_output(['git','rev-parse','HEAD'],text=True).strip()
local=httpx.Client(base_url='http://127.0.0.1:18101',headers={'Authorization':'Bearer '+os.environ['DEV_ADMIN_API_TOKEN']},timeout=30)
gh=httpx.Client(base_url='https://api.github.com',headers={'Authorization':'Bearer '+os.environ['GITHUB_API_TOKEN'],'Accept':'application/vnd.github+json','X-GitHub-Api-Version':'2022-11-28'},timeout=30)
main=gh.get(f'/repos/{repo}/commits/main'); main.raise_for_status(); assert main.json()['sha']==sha,'main moved: rerun against latest main'
p=local.post('/api/projects',json={'repository':repo}); p.raise_for_status(); pid=p.json()['id']
key=str(uuid.uuid4()); url=f'/api/projects/{pid}/deployments'; body={'commit_sha':sha,'environment':'staging'}
r=local.post(url,json=body,headers={'Idempotency-Key':key});r.raise_for_status(); result=r.json(); assert r.status_code==202 and result['status']=='workflow_dispatched'
repeat=local.post(url,json=body,headers={'Idempotency-Key':key}); repeat.raise_for_status(); assert repeat.json()['id']==result['id']
audit=local.get('/api/events');audit.raise_for_status(); assert len(audit.json())==1 and audit.json()[0]['deployment_id']==result['id']
for _ in range(40):
    runs=gh.get(f'/repos/{repo}/actions/workflows/build-demo.yml/runs',params={'event':'workflow_dispatch','head_sha':sha,'per_page':100});runs.raise_for_status()
    matches=[run for run in runs.json()['workflow_runs'] if run['display_title']=='StackFlow release '+result['id']]
    if matches:
        assert len(matches)==1
        print('PASS: authorized API dispatch, idempotent repeat, audit and real correlated GitHub run:',matches[0]['html_url'])
        break
    time.sleep(3)
else: raise RuntimeError('No correlated GitHub Actions run was observed')
print('Dispatch accepted only: inspect the linked release CI for publication and scan results. No deployment was performed.')
PY
