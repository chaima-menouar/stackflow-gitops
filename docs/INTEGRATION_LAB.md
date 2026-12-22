# Integration acceptance lab

This test path is deliberately separated from the real release. It uses a fresh kind cluster, a private local image registry and a disposable Git server containing copies of the existing Kustomize overlays. Two real demo images are built with version metadata and pushed by digest. Argo CD reads actual Git revisions, checks staging readiness, and performs explicit manual lab production sync. Two Git commits are reverted to rehearse rollback. No actual production Git ref, deployment or credential is touched.

The Compose job uses a unique project name and generated secrets. It checks actual PostgreSQL-backed writes through the Vite proxy, auth and deploy guards, persistence across backend restart, two real Prometheus target samples and a provisioned Grafana dashboard. A real GitHub workflow dispatch from the portal still requires a server-only, narrowly scoped GitHub credential; it is not simulated in the integration workflow. The local admin token is not OAuth.

Run on a clean host with Docker, Compose, kind, kubectl, Helm, Git and Python, with ports 5001, 18080, 5173, 8000, 8001, 9090 and 3000 free:

```bash
bash scripts/compose-smoke.sh
bash scripts/gitops-lab.sh
```

Or open GitHub Actions → StackFlow Integration Lab and inspect both jobs. Each step fails if an expected condition is not observed. Logs show Git revision, running digest and ready endpoint for lab releases. The lab is disposable; production promotion remains an independently reviewed PR and manual sync. Do not apply the real zero-digest overlays until an approved GHCR release is available.

# Remaining real environment acceptance

- Confirm the live GHCR package and scan are current, and merge a reviewed staging release proposal.
- Securely configure the portal's GitHub Actions credential and verify the actual dispatch/run correlation.
- Bootstrap the user's own kind cluster, verify the real staging application, and obtain approval before production promotion.
- Verify the deployed image digest, health and monitoring in that cluster; rehearse rollback via approved Git revert.
- GitHub OAuth and multi-user RBAC require a registered OAuth/GitHub App, identity and role policy decisions, migrations and separate security acceptance. Do not claim these are implemented.
