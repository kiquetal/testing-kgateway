# testing-kgateway

Hands-on lab: **kgateway** (Kubernetes Gateway API) as the edge gateway in front of an **Istio** mesh, replacing an Istio ingress gateway plus a separate API gateway without changing the mesh's ext_authz layer. Everything runs on minikube, with versions pinned in [versions.env](versions.env).

## What is tested

| Area | Result | Details |
|---|---|---|
| kgateway → sidecar workloads under STRICT mTLS | 200. The gateway namespace is in the ambient mesh, and ztunnel carries HBONE mTLS to the sidecars. The sidecar sees `spiffe://cluster.local/ns/kgateway-system/sa/http`. | [docs/sidecar.md](docs/sidecar.md) |
| Path routing under one base path | one `PathPrefix` rule covers every path, method and query, with the path unchanged. Outside the prefix, kgateway returns 404. | [docs/path-routing.md](docs/path-routing.md) |
| JWT at the gateway, two IdPs | Keycloak realms `issuer-a` and `issuer-b`: either token gets 200. A missing, garbage, tampered, unknown-issuer or expired token gets 401. The token is forwarded for ext_authz. | [docs/jwt-gateway.md](docs/jwt-gateway.md) |
| Public routes by label | JWT is on for every route of the Gateway. A route labeled `kgw-lab/auth: public` by its developer needs no token. A new route without the label gets 401. | [docs/jwt-gateway.md](docs/jwt-gateway.md#default-closed-public-routes-by-label) |
| External IdP over HTTPS | A second IdP outside the cluster (private CA) next to the in-cluster one: `Backend` + `BackendConfigPolicy` TLS. Its tokens get 200. A wrong CA or a stopped IdP gives 401 for that IdP only. | [docs/jwt-gateway.md](docs/jwt-gateway.md#external-idp-over-https-private-ca) |
| Custom 401 | gateway 401s return JSON with `x-auth-error: jwt`, the fixed message `Authentication Failed`, a `request_id` and no path. The reason is only in the log. Backend 401s are left unchanged. | [docs/jwt-gateway.md](docs/jwt-gateway.md) |
| 401 access log | one JSON line per 401 on the gateway log. `response_code_details` `jwt_authn_*` plus an empty upstream marks a gateway 401, and `via_upstream` marks a backend 401. No token and no query string are logged. | [docs/jwt-gateway.md](docs/jwt-gateway.md#401-access-log-task-6-part-2) |
| Thin access log | one JSON line per request: status, `flags` (`-` = from the service, `UH`/`NR` = from the gateway), duration, method, path without query, request ID. The 401 line is kept. | [docs/access-log.md](docs/access-log.md) |
| Request ID | a caller's `x-request-id` is kept (`preserveExternalRequestId`), otherwise the gateway creates one. The app receives the same ID the gateway logs. | [docs/access-log.md](docs/access-log.md#request-id-the-identifier-across-services) |
| App calls an external API | external 503 or down: the app returns 503 with an `x-error-code`, the gateway line shows `flags -` (from the app). One request ID reaches the external service when the app copies it. | [docs/access-log.md](docs/access-log.md#a-real-external-call-tested) |
| API id from the route | each HTTPRoute sets `x-api-id` with a header filter, the gateway removes a client value first, and the authorizer picks the API from it. A client cannot choose the id. | [docs/ext-authz.md](docs/ext-authz.md#the-route-tells-the-authorizer-which-api-it-is-x-api-id-tested-2026-12-29) |
| ext_authz audit | A daily read-only CronJob lists every route with its edge auth and whether its workload runs ext_authz. A protected route without ext_authz fails the Job. | [docs/ext-authz.md](docs/ext-authz.md#daily-audit) |
| ext_authz kept in the mesh (sidecar) | A `CUSTOM` `AuthorizationPolicy` selected by label calls a Go service. It returns 200 (allow) or 403 (deny) from the JWT `azp` claim and the path. Gateway 401s never reach it. | [docs/ext-authz.md](docs/ext-authz.md) |

Diagrams: [docs/architecture.md](docs/architecture.md). Flags and labels, and why: [docs/flags-and-labels.md](docs/flags-and-labels.md). Plan and next tasks: [docs/PLAN.md](docs/PLAN.md). Not built yet: the ambient path with a waypoint (and ext_authz there).

## How it was run

Each result was produced on minikube with the lab's manifests, scripts and `make` targets (`make up`, `make keycloak`, `make deploy-sidecar`, `make deploy-jwt`, `make test-sidecar test-paths test-jwt test-extauthz test-401 test-access-log test-external test-auth-label test-idp-ext test-audit`). Those runnable files are kept in a private repo. This repo has the results, diagrams and design notes. File names in the docs, such as `manifests/common/local-replies.yaml`, refer to that private repo.

## Stack

kgateway v2.5.3, Gateway API v1.7.0, Istio 1.32.2 (sidecar and ambient), Keycloak 26.8.4. Installed with Helm. Docs checked against kgateway.dev, istio.io and gateway-api.sigs.k8s.io.
