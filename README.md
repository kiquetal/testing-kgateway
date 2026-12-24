# testing-kgateway

Hands-on lab showing **kgateway** as the API gateway layer (Kubernetes **Gateway API**) in front of an **Istio** mesh, in both **sidecar** and **ambient** modes, on minikube.

What is tested:

- Routing from kgateway into sidecar and ambient namespaces (same backend app in both)
- JWT validation at the gateway with **multiple issuers** and **per-route** provider selection
- Custom **401** response (JSON body, content-type, header)
- Istio `RequestAuthentication` and claim-based rules inside the mesh (phase 2, not in the first phase)
- Migration from KrakenD to kgateway, keeping the existing Istio HTTP ext_authz, enforced by an `AuthorizationPolicy` with `action: CUSTOM` on selected services (phase 1). See [docs/krakend-migration.md](docs/krakend-migration.md)

## Status (2026-12-23)

Working on minikube `kgw` (checked with `make verify-install` and `scripts/get-token.sh`):

- Gateway API CRDs v1.7.0, Istio 1.32.2 (istiod, istio-cni, ztunnel), kgateway v2.5.3 controller
- Keycloak 26.8.4 with realms `issuer-a` and `issuer-b`. Tokens are issued and the JWKS is reachable in the cluster.
- Sidecar path ([docs/sidecar.md](docs/sidecar.md)): kgateway `Gateway` → `HTTPRoute` → httpbin in `demo-sidecar` returns 200 under STRICT mTLS. The gateway namespace is labeled ambient, and the sidecar sees the caller as `spiffe://cluster.local/ns/kgateway-system/sa/http`. Run `make deploy-sidecar` and `make test-sidecar`.

- JWT at the gateway ([docs/jwt-gateway.md](docs/jwt-gateway.md)): two providers (Keycloak `issuer-a`, `issuer-b`) on the invoices route. Either token gets a 200. A missing, garbage, tampered or unknown-issuer token gets a 401, and the token is forwarded to the backend. Run `make deploy-jwt` and `make test-jwt`.

- External IdP over HTTPS, public or private CA (design, not tested): [docs/jwt-external-idp-tls.md](docs/jwt-external-idp-tls.md)
- Custom 401: gateway 401s return a JSON body with an `x-auth-error: jwt` header. A backend 401 is left unchanged.

Not built yet: the ambient path, the gateway-wide JWT policy, ext_authz and the 401 access log. The migration and ext_authz docs are designs from the official docs, not tested. See [docs/PLAN.md](docs/PLAN.md) for the task list.

Path routing under one base path (tested): [docs/path-routing.md](docs/path-routing.md)

Day 2 scaling notes (design, not tested): [docs/day2-scaling.md](docs/day2-scaling.md)

## Pinned versions

See [versions.env](versions.env). Install uses Helm for Istio and kgateway (no dependency on a local `istioctl`).

## Quickstart

```sh
make check-tools
make up          # minikube, Gateway API, Istio, kgateway
make keycloak    # JWT issuer: realms issuer-a and issuer-b
scripts/get-token.sh a   # access token from issuer-a
```

More targets are added as the tasks land.
