# testing-kgateway project rules

Lab: kgateway (Gateway API edge proxy) in front of an Istio mesh, sidecar (`demo-sidecar`) and ambient (`demo-ambient`, ztunnel + waypoint), on minikube profile `kgw`. Plan and task list: `docs/PLAN.md`.

- Pinned versions live only in `versions.env` (in the playbook repo). Scripts and Makefile source it. Do not hardcode versions elsewhere.
- Verify CRD field names against official docs or `kubectl explain` before writing manifests. Docs: kgateway.dev/docs/envoy/latest (append `.md` for Markdown), istio.io/latest/docs.
- Istio Helm repo is `https://blob.istio.io/istio-release/charts` (the old GCS bucket returns 403).
- kgateway is a standalone edge gateway with its own Envoy, not an Istio ingress gateway. It sits outside the mesh and sends traffic to the sidecar and ambient namespaces.
- JWT at the gateway: `GatewayExtension` + `TrafficPolicy`. Custom 401: `ListenerPolicy` `localReplies`.
- Ambient ingress: ingress controllers that send to pods directly skip the waypoint. Check the kgateway "Istio > Ambient > Ingress" docs for how to route via the Service/waypoint.
- Workflow: one task from `docs/PLAN.md` at a time, small conventional commits (feat/fix/docs/chore), push to `main`. Ask before deleting clusters (`make down`) or creating public resources.
- Never commit keys, tokens or `.tmp/` (see `.gitignore`).
- Docs validation: use the `@kgateway-docs` MCP (`https://search.solo.io/mcp`, linked from kgateway.dev "Connect to Docs MCP") with product `kgateway-oss` for kgateway, `gateway-api` for Gateway API. Use OSS sources only (kgateway-oss, gateway-api, istio.io). Do not use features or behavior validated only in Solo Enterprise or Gloo docs. Validate claims before drawing diagrams, and mark anything not yet tested as "verify in lab".

## Public vs private (two repos)

- Public repo `testing-kgateway` (this one): README, `docs/` (results, explanations, tables), `docs/diagrams/` (`.drawio` + `.png`) and `scripts/export-drawio.sh`. Docs may **name** manifests and show short illustrative YAML snippets, but **no file meant to be applied or executed against Kubernetes** lives here.
- Private repo `testing-kgateway-playbook` (`/mydata/codes/2026/testing-kgateway-playbook`): everything runnable on the cluster (`manifests/`, install/deploy/token `scripts/`, `tests/`, `Makefile`, `versions.env`), plus migration runbooks and environment-specific notes.
- Create or change manifests, scripts, tests, the Makefile and `versions.env` **only in the playbook repo**, and run `make` from there. Then document the result in the public repo's `docs/`.
- Keep environment specifics out of the public repo (real hostnames, namespaces, IdP tenants, configs, 401 formats).

## Cluster for this agent

- Use only the minikube profile **`kgw`** (docker driver, kube context `kgw`). It runs Istio (istiod, istio-cni, ztunnel), kgateway, Keycloak and the `demo-sidecar` apps.
- Before any cluster command, check `kubectl config current-context` is `kgw`. If it is not, stop and ask. Do not switch to or change other profiles (`ambient-demo`, `ambient-lab`, `auth-ext`, `keda`, ...).
- Pass the profile explicitly to minikube commands (`minikube -p kgw ...`). `MINIKUBE_PROFILE=kgw` is pinned in the playbook's `versions.env`.
- Never run `make down` or `minikube delete -p kgw` without asking.

## Where things are (as of 2026-12-29)

- Status and next steps: `docs/PLAN.md` (next: path normalization tests, then task 4 ambient, then task 10 NetworkPolicy).
- Tested results here: `docs/jwt-gateway.md` (JWT, public by label, custom 401, 401 log, audience, external IdP), `docs/ext-authz.md` (ext_authz, audience per API, daily audit, `x-api-id` from the route), `docs/access-log.md` (thin access log, request ID, external API call), `docs/sidecar.md`, `docs/path-routing.md`.
- Runbooks, production guides with warnings, and runnable files: the playbook repo (`docs/prod-*.md`, `docs/walkthrough.md`). Search the "testing-kgateway-playbook repo" knowledge base for those.
- Pause/resume the lab from the playbook: `make lab-stop` / `make lab-start`.

- Verify before answering: check the current state (cluster, containers, files, commits) with a command before stating it. If not checked, say so. Re-read commands before giving them to the user.
