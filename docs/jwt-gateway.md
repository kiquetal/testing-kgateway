# JWT at the gateway (task 5)

Status: part 1 done (providers defined, not enforced). Part 2 (TrafficPolicy and tests) is next.

## Part 1: providers (2026-12-23)

One `GatewayExtension` named `jwt` in `kgateway-system` defines two JWT providers. A token that validates against either one is accepted.

| Provider | Issuer (`iss`) | JWKS | `aud` | `forwardToken` |
|---|---|---|---|---|
| `idp1` | `http://keycloak.keycloak.svc.cluster.local:8080/realms/issuer-a` | `.../realms/issuer-a/protocol/openid-connect/certs` | `kgw-lab` | `true` |
| `idp2` | `http://keycloak.keycloak.svc.cluster.local:8080/realms/issuer-b` | `.../realms/issuer-b/protocol/openid-connect/certs` | `kgw-lab` | `true` |

```
kgateway-system                                   keycloak
+--------------------------+   backendRef        +---------------------------+
| GatewayExtension jwt     |-------------------->| Service keycloak :8080    |
|  idp1 (issuer-a)         |   allowed by        |  /realms/issuer-a/...certs|
|  idp2 (issuer-b)         |   ReferenceGrant -->|  /realms/issuer-b/...certs|
+--------------------------+   (in keycloak)     +---------------------------+
          ^
          | not referenced yet (no TrafficPolicy), so nothing is enforced
```

Files: `manifests/common/jwt-gatewayextension.yaml`, `manifests/keycloak/referencegrant.yaml`.

### Fields checked with `kubectl explain`

| Field | Note |
|---|---|
| `spec.jwt.providers[].name`, `jwks` | required |
| `jwks.remote.url`, `jwks.remote.backendRef` | required. `backendRef.kind` defaults to `Service`, and `port` is required for a Service (service port, not target port) |
| `jwks.remote.cacheDuration` | default 5 minutes |
| `spec.jwt.validationMode` | `Strict` (default), `AllowMissing`, `AllowMissingOrFailed` |
| `spec.type` | deprecated, has no effect. That is why the `TYPE` column of `kubectl get gatewayextension` is empty |

The `ReferenceGrant` is needed because the Keycloak Service is in another namespace. In kgateway's default `PERMISSIVE` mode, `jwks.remote.backendRef` to a Service in another namespace is checked (kgateway.dev/docs/envoy/latest/install/advanced, "Reference validation by mode").

### Results

| Check | Result |
|---|---|
| `kubectl apply` of both resources | accepted by the API server (CRD validation passed) |
| `GatewayExtension` status | empty. Expected while no policy references it, verify in part 2 |
| JWKS URLs from a pod in `kgateway-system` (ambient namespace) | 200 for both realms |
| Request through kgateway with no token / `Bearer garbage` | 200 / 200, nothing enforced yet (baseline) |
| `make test-sidecar`, `make test-paths` | still pass |

## Part 2 (next)

`TrafficPolicy` on the Gateway with `jwtAuth.extensionRef: jwt`, then `tests/test-jwt.sh`: token from IdP1 or IdP2 → 200; no, expired, tampered or unknown-issuer token → 401; the backend still receives `Authorization`.
