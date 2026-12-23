# testing-kgateway

Hands-on lab showing **kgateway** as the API gateway layer (Kubernetes **Gateway API**) in front of an **Istio** mesh, in both **sidecar** and **ambient** modes, on minikube.

What is tested:

- Routing from kgateway into sidecar and ambient namespaces (same backend app in both)
- JWT validation at the gateway with **multiple issuers** and **per-route** provider selection
- Custom **401** response (JSON body, content-type, header)
- Istio `RequestAuthentication` and claim-based rules inside the mesh (phase 2, not in the first phase)
- Migration from KrakenD to kgateway, keeping the existing Istio HTTP ext_authz, enforced by an `AuthorizationPolicy` with `action: CUSTOM` on selected services (phase 1). See [docs/krakend-migration.md](docs/krakend-migration.md)

Status: work in progress. See [docs/PLAN.md](docs/PLAN.md) for the plan and task list.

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
