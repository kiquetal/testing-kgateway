# testing-kgateway project rules

Lab: kgateway (Gateway API edge proxy) in front of an Istio mesh, sidecar (`demo-sidecar`) and ambient (`demo-ambient`, ztunnel + waypoint), on minikube profile `kgw`. Plan and task list: `docs/PLAN.md`.

- Pinned versions live only in `versions.env`. Scripts and Makefile source it. Do not hardcode versions elsewhere.
- Verify CRD field names against official docs or `kubectl explain` before writing manifests. Docs: kgateway.dev/docs/envoy/latest (append `.md` for Markdown), istio.io/latest/docs.
- Istio Helm repo is `https://blob.istio.io/istio-release/charts` (the old GCS bucket returns 403).
- kgateway is a standalone edge gateway with its own Envoy, not an Istio ingress gateway. It sits outside the mesh and sends traffic to the sidecar and ambient namespaces.
- JWT at the gateway: `GatewayExtension` + `TrafficPolicy`. Custom 401: `ListenerPolicy` `localReplies`.
- Ambient ingress: ingress controllers that send to pods directly skip the waypoint. Check the kgateway "Istio > Ambient > Ingress" docs for how to route via the Service/waypoint.
- Workflow: one task from `docs/PLAN.md` at a time, small conventional commits (feat/fix/docs/chore), push to `main`. Ask before deleting clusters (`make down`) or creating public resources.
- Never commit keys, tokens or `.tmp/` (see `.gitignore`).
- Docs validation: use the `@kgateway-docs` MCP (`https://search.solo.io/mcp`, linked from kgateway.dev "Connect to Docs MCP") with product `kgateway-oss` for kgateway, `gateway-api` for Gateway API. Use OSS sources only (kgateway-oss, gateway-api, istio.io). Do not use features or behavior validated only in Solo Enterprise or Gloo docs. Validate claims before drawing diagrams, and mark anything not yet tested as "verify in lab".
