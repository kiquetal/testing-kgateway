# testing-kgateway

Hands-on lab: **kgateway** (Kubernetes Gateway API) as the edge gateway in front of an **Istio** mesh, replacing an Istio ingress gateway plus a separate API gateway without changing the mesh's ext_authz layer. Everything runs on minikube, with versions pinned in [versions.env](versions.env).

## What is tested

| Area | Result | Details |
|---|---|---|
| kgateway → sidecar workloads under STRICT mTLS | 200. The gateway namespace is in the ambient mesh, and ztunnel carries HBONE mTLS to the sidecars. The sidecar sees `spiffe://cluster.local/ns/kgateway-system/sa/http`. | [docs/sidecar.md](docs/sidecar.md) |
| Path routing under one base path | one `PathPrefix` rule covers every path, method and query, with the path unchanged. Outside the prefix, kgateway returns 404. | [docs/path-routing.md](docs/path-routing.md) |
| JWT at the gateway, two IdPs | Keycloak realms `issuer-a` and `issuer-b`: either token gets 200. A missing, garbage, tampered, unknown-issuer or expired token gets 401. The token is forwarded for ext_authz. | [docs/jwt-gateway.md](docs/jwt-gateway.md) |
| Custom 401 | gateway 401s return JSON with `x-auth-error: jwt`. Backend 401s are left unchanged. | [docs/jwt-gateway.md](docs/jwt-gateway.md) |

Diagrams: [docs/architecture.md](docs/architecture.md). Flags and labels, and why: [docs/flags-and-labels.md](docs/flags-and-labels.md). Plan and next tasks: [docs/PLAN.md](docs/PLAN.md). Not built yet: ext_authz in the lab, the ambient path with a waypoint, and the 401 access log.

## Run it

```sh
make check-tools
make up              # minikube, Gateway API CRDs, Istio (ambient profile), kgateway
make keycloak        # JWT issuer: realms issuer-a and issuer-b
make deploy-sidecar  # Gateway, demo-sidecar, httpbin, invoices-api, routes, STRICT mTLS
make deploy-jwt      # JWT providers, policy on the invoices route, custom 401
make test-sidecar test-paths test-jwt
```

## Stack

kgateway v2.5.3, Gateway API v1.7.0, Istio 1.32.2 (sidecar and ambient), Keycloak 26.8.4. Installed with Helm. Docs checked against kgateway.dev, istio.io and gateway-api.sigs.k8s.io.
