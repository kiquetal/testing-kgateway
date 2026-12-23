# JWT at the gateway (task 5)

Status: parts 1 and 2 done and tested (`make deploy-jwt`, `make test-jwt`), including token expiry.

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

## Part 2: enforce on the invoices route (2026-12-23)

A `TrafficPolicy` in `demo-sidecar` targets only the `invoices` HTTPRoute. The `httpbin` route has no policy and stays open.

```yaml
apiVersion: gateway.kgateway.dev/v1alpha1
kind: TrafficPolicy
metadata:
  name: invoices-jwt
  namespace: demo-sidecar          # same namespace as the HTTPRoute
spec:
  targetRefs:
    - { group: gateway.networking.k8s.io, kind: HTTPRoute, name: invoices }
  jwtAuth:
    extensionRef: { name: jwt, namespace: kgateway-system }
```

```
client --> kgateway proxy
             |-- api.example.com /v1/mobile/invoices/*  -- TrafficPolicy invoices-jwt --> jwt_authn (idp1 OR idp2)
             |        valid token  -> invoices-api (Authorization forwarded)
             |        otherwise    -> 401 from kgateway, backend not called
             '-- sidecar.example.com/*  -- no policy --> httpbin (open)
```

Status: `Accepted=True` (Policy accepted), `Attached=True` (Attached to all targets). The `GatewayExtension` still shows no status after it is referenced, so an empty status is normal for this kgateway version.

### Results (`make test-jwt`)

| Request | Status | Body from kgateway |
|---|---|---|
| invoices, token from idp1 (issuer-a) | 200 | |
| invoices, token from idp2 (issuer-b) | 200 | |
| invoices, no token | 401 | `Jwt is missing` |
| invoices, `Bearer garbage` | 401 | `Jwt is not in the form of Header.Payload.Signature ...` |
| invoices, idp1 token with a changed signature | 401 | `Jwt verification fails` |
| invoices, token with issuer `https://unknown.example.com/` | 401 | `Jwt issuer is not configured` |
| httpbin (no policy), no token | 200 | |
| backend receives `Authorization` | yes, the original token (`forwardToken: true`) | |

The 401 bodies are Envoy's default local replies. Task 6 replaces them with a custom JSON body.

### Token expiry (tested by hand, 2026-12-23)

Keycloak tokens live 300s (`accessTokenLifespan` in `manifests/keycloak/realms/*.json`). kgateway adds a clock skew of 60s by default (`providers[].clockSkew`, "If unspecified, the Envoy default of 60s is used"). So a token is accepted until `exp + 60s`.

| Time | Same token | Result |
|---|---|---|
| 20:08:07 | just issued (iat 20:07:52, exp 20:12:52) | 200 |
| 20:13:59 | after exp + 60s skew | 401 `Jwt is expired` |

Not in `make test-jwt`, because it needs a 6-minute wait.

### Example 401 (no token)

```
HTTP/1.1 401 Unauthorized
www-authenticate: Bearer realm="http://api.example.com/v1/mobile/invoices/get"
content-length: 14
content-type: text/plain
server: envoy

Jwt is missing
```

No `x-envoy-upstream-service-time` header, so the backend was not called. Task 6 replaces this text body with a custom JSON body.

### Not tested yet

| Case | Why |
|---|---|
| Wrong audience | needs a client without the `kgw-lab` audience mapper |
| Gateway-wide policy (`targetRefs` kind `Gateway`) | next step, matches the KrakenD "JWT on every route" setup |
