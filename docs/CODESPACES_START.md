# Private Codespaces lab

Create a private Codespace using the smallest machine that fits the portal and monitoring. Codespaces consume personal included quota and may incur compute and storage charges if the quota is exceeded. Stop the Codespace when done; stopped workspaces can still incur storage usage. This is a development workspace, not an always-on production hosting service.

The devcontainer starts the Compose portal, PostgreSQL, demo API, Prometheus and Grafana after startup. If it is not running, use `bash scripts/start-codespaces.sh`. Only the portal, demo, Prometheus and Grafana ports are forwarded; verify **Private** visibility in VS Code's PORTS pane, and never make the admin backend public. The local API and Grafana secrets are created in `.env` (mode 600, gitignored) and not printed by the script. Read the file privately in your workspace when you need to sign in. Do not copy its contents into chat or GitHub issues.

For genuine dispatch, in GitHub Settings > Codespaces secrets, create `STACKFLOW_GITHUB_API_TOKEN` containing a fine-grained token restricted to this repository, with Actions read/write and Contents read as needed. The server reads it from the environment only; never paste it into the browser. Restart the Codespace to inject updated secrets, then re-run the start script. The GitHub Actions dispatch acceptance workflow can verify real remote dispatch without a permanent personal token; it uses an ephemeral job credential.

For networking problems, follow `docs/CODESPACES_NETWORK_WORKAROUND.md` and opt in with `STACKFLOW_CODESPACES_HOST_NETWORK=true bash scripts/start-codespaces.sh` only in a private workspace. Keep the normal and override variants separate; do not start both at once.

The kind/Argo CD lab needs extra compute and a suitable nested Docker environment; use the isolated CI job for its acceptance test before attempting real staging deployment here. Do not apply the production application without reviewed promotion.
