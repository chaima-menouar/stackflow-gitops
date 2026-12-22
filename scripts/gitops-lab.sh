#!/usr/bin/env bash
# Ephemeral release rehearsal; never uses a pre-existing kubeconfig or GHCR credentials.
set -euo pipefail
cd "$(dirname "$0")/.."
for tool in docker kind kubectl helm git python3 curl; do command -v "$tool" >/dev/null; done
export KUBECONFIG="$(mktemp)"
LAB=$(mktemp -d)
CLUSTER="stackflow-ci-${GITHUB_RUN_ID:-$$}"
REG="$CLUSTER-registry"
GIT_SERVER="$CLUSTER-git"
cleanup() {
  kind delete cluster --name "$CLUSTER" || true
  docker rm -f "$GIT_SERVER" "$REG" >/dev/null 2>&1 || true
  rm -rf "$LAB" "$KUBECONFIG"
}
trap cleanup EXIT
# Never attach to or delete a pre-existing named cluster/container.
if kind get clusters | grep -Fxq "$CLUSTER" || docker inspect "$REG" >/dev/null 2>&1 || docker inspect "$GIT_SERVER" >/dev/null 2>&1; then trap - EXIT; echo 'Lab name already in use' >&2; exit 1; fi
docker run -d --name "$REG" -p 127.0.0.1:5001:5000 registry:2
kind create cluster --name "$CLUSTER" --wait 180s
kubectl config use-context "kind-$CLUSTER"
docker network connect kind "$REG"
for node in $(kind get nodes --name "$CLUSTER"); do
  docker exec "$node" mkdir -p /etc/containerd/certs.d/localhost:5001
  printf '[host."http://%s:5000"]\n' "$REG" | docker exec -i "$node" cp /dev/stdin /etc/containerd/certs.d/localhost:5001/hosts.toml
done
# Build/push two actual distinct versions and capture immutable registry manifest digests.
for version in v1 v2; do
  image="localhost:5001/stackflow-demo:$version"
  docker build --build-arg APP_VERSION="$version" -t "$image" services/demo-app
  docker push "$image" | tee "$LAB/$version.push"
  sed -nE 's/.*digest: (sha256:[0-9a-f]{64}).*/\1/p' "$LAB/$version.push" | tail -1 > "$LAB/$version.digest"
  grep -Eq '^sha256:[0-9a-f]{64}$' "$LAB/$version.digest"
done
V1=$(cat "$LAB/v1.digest"); V2=$(cat "$LAB/v2.digest"); test "$V1" != "$V2"
# A real, private ephemeral Git repository. Argo CD reads it over HTTP on the kind network.
mkdir -p "$LAB/work" "$LAB/git"
cp -R apps "$LAB/work/"
git init --initial-branch=main "$LAB/work"
git -C "$LAB/work" config user.name 'StackFlow Integration Lab'
git -C "$LAB/work" config user.email 'lab@example.invalid'
git init --bare --initial-branch=main "$LAB/git/repo.git"
git -C "$LAB/work" remote add origin "$LAB/git/repo.git"
change_digest() {
  python3 - "$LAB/work/apps/demo/overlays/$1/kustomization.yaml" "$2" <<'PY'
import sys,re
from pathlib import Path
p=Path(sys.argv[1]); s=p.read_text()
s=re.sub(r'newName: .*', 'newName: localhost:5001/stackflow-demo', s)
s=re.sub(r'digest: sha256:[a-f0-9]{64}', 'digest: '+sys.argv[2], s)
p.write_text(s)
PY
}
publish_git() {
  git -C "$LAB/work" add apps
  git -C "$LAB/work" commit -m "$1" >&2
  git -C "$LAB/work" push origin main >&2
  git --git-dir="$LAB/git/repo.git" update-server-info
  git -C "$LAB/work" rev-parse HEAD
}
change_digest staging "$V1"; change_digest production "$V1"
REV1=$(publish_git 'Initial immutable lab version')
chmod -R a+rX "$LAB/git"
docker run -d --name "$GIT_SERVER" --network kind -v "$LAB/git:/usr/share/nginx/html:ro" nginx:alpine
GIT_IP=$(docker inspect -f '{{(index .NetworkSettings.Networks "kind").IPAddress}}' "$GIT_SERVER")
REPO="http://$GIT_IP/repo.git"
helm repo add argo https://argoproj.github.io/argo-helm
helm repo update argo
helm upgrade --install argocd argo/argo-cd --version 7.8.10 -n argocd --create-namespace --wait --timeout 10m
# Use original AppProject and Application policies, only rewrite the lab Git endpoint.
for file in argocd/project.yaml argocd/demo-staging.yaml argocd/demo-production.yaml; do
  sed "s|https://github.com/chaima-menouar/stackflow-gitops.git|$REPO|g" "$file" | kubectl apply -f -
done
wait_release() {
  local env=$1 rev=$2 digest=$3 version=$4
  local app="stackflow-demo-$env" ns="demo-$env"
  local sync health current
  for _ in {1..100}; do
    kubectl -n argocd annotate applications.argoproj.io "$app" argocd.argoproj.io/refresh=normal --overwrite >/dev/null
    read -r sync health current < <(kubectl -n argocd get applications.argoproj.io "$app" -o json | python3 -c 'import json,sys;s=json.load(sys.stdin).get("status",{}); print(s.get("sync",{}).get("status","unknown"),s.get("health",{}).get("status","unknown"),s.get("sync",{}).get("revision","unknown"))')
    if [[ $sync == Synced && $health == Healthy && $current == "$rev" ]]; then break; fi
    sleep 5
  done
  [[ $sync == Synced && $health == Healthy && $current == "$rev" ]]
  kubectl -n "$ns" rollout status deployment/demo-api --timeout=120s
  test "$(kubectl -n "$ns" get deployment demo-api -o jsonpath='{.spec.template.spec.containers[0].image}')" = "localhost:5001/stackflow-demo@$digest"
  kubectl -n "$ns" get pods -l app.kubernetes.io/name=demo-api -o json | python3 -c 'import sys,json; d=sys.argv[1]; pods=[p for p in json.load(sys.stdin)["items"] if not p["metadata"].get("deletionTimestamp")]; assert pods; assert all(any(c.get("ready") and d in c.get("imageID", "") for c in p["status"].get("containerStatuses",[])) for p in pods)' "$digest"
  kubectl -n "$ns" port-forward svc/demo-api 18080:80 > "$LAB/port-forward.log" 2>&1 & local pid=$!
  for _ in {1..20}; do if curl -fsS http://127.0.0.1:18080/health/ready >/dev/null 2>&1; then break; fi; sleep 1; done
  curl -fsS http://127.0.0.1:18080/health/ready | python3 -c 'import sys,json;assert json.load(sys.stdin)["status"]=="ready"'
  curl -fsS http://127.0.0.1:18080/ | python3 -c 'import sys,json;assert json.load(sys.stdin)["version"]==sys.argv[1]' "$version"
  kill "$pid"; wait "$pid" || true
  echo "PASS $env: Git $rev, observed digest $digest, readiness and version $version"
}
manual_sync() {
  local revision=$1
  kubectl -n argocd patch applications.argoproj.io stackflow-demo-production --type merge -p "{\"operation\":{\"initiatedBy\":{\"username\":\"integration-lab\"},\"sync\":{\"revision\":\"$revision\",\"syncStrategy\":{\"hook\":{}}}}}"
}
wait_release staging "$REV1" "$V1" v1
# Lab only: production must not auto-sync; manually issue sync after verified staging.
if kubectl -n demo-production get deployment demo-api >/dev/null 2>&1; then echo 'Unexpected production auto-sync' >&2; exit 1; fi
manual_sync "$REV1"
wait_release production "$REV1" "$V1" v1
change_digest staging "$V2"; REV2=$(publish_git 'Stage v2')
wait_release staging "$REV2" "$V2" v2
change_digest production "$V2"; REV3=$(publish_git 'Promote identical tested v2 digest')
wait_release staging "$REV3" "$V2" v2
# Production still v1 before explicit lab sync.
test "$(kubectl -n demo-production get deployment demo-api -o jsonpath='{.spec.template.spec.containers[0].image}')" = "localhost:5001/stackflow-demo@$V1"
manual_sync "$REV3"
wait_release production "$REV3" "$V2" v2
# Roll back desired state via a real Git revert of the two release commits.
git -C "$LAB/work" revert --no-edit "$REV3" "$REV2"
git -C "$LAB/work" push origin main
git --git-dir="$LAB/git/repo.git" update-server-info
ROLLBACK=$(git -C "$LAB/work" rev-parse HEAD)
wait_release staging "$ROLLBACK" "$V1" v1
manual_sync "$ROLLBACK"
wait_release production "$ROLLBACK" "$V1" v1
echo 'PASS: real kind/Argo CD, two immutable images, manual production gate and Git revert rollback (isolated lab only)'
