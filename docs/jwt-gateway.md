# JWT at the gateway (task 5)

> The manifests, scripts and tests named on this page are in the lab's private repo. This page documents the setup and the results.

Status: parts 1 and 2 done and tested (`make deploy-jwt`, `make test-jwt`), including token expiry.

## Part 1: providers (2026-12-23)

One `GatewayExtension` named `jwt` in `kgateway-system` defines two JWT providers. A token that validates against either one is accepted.

| Provider | Issuer (`iss`) | JWKS | `aud` | `forwardToken` |
|---|---|---|---|---|
| `idp1` | `http://keycloak.keycloak.svc.cluster.local:8080/realms/issuer-a` | `.../realms/issuer-a/protocol/openid-connect/certs` | not checked here (ext_authz) | `true` |
| `idp2` | `http://keycloak.keycloak.svc.cluster.local:8080/realms/issuer-b` | `.../realms/issuer-b/protocol/openid-connect/certs` | not checked here (ext_authz) | `true` |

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

The 401 bodies were Envoy's default local replies. They now use a custom JSON body (see below).

### Token expiry (tested by hand, 2026-12-23)

Keycloak tokens live 300s (`accessTokenLifespan` in `manifests/keycloak/realms/*.json`). kgateway adds a clock skew of 60s by default (`providers[].clockSkew`, "If unspecified, the Envoy default of 60s is used"). So a token is accepted until `exp + 60s`.

| Time | Same token | Result |
|---|---|---|
| 20:08:07 | just issued (iat 20:07:52, exp 20:12:52) | 200 |
| 20:13:59 | after exp + 60s skew | 401 `Jwt is expired` |

Not in `make test-jwt`, because it needs a 6-minute wait.

### Custom 401 JSON body (task 6, part 1)

A `ListenerPolicy` on the Gateway (`manifests/common/local-replies.yaml`) maps every 401 that kgateway generates to a JSON body and adds the header `x-auth-error: jwt`. Since 2026-12-29 the body has a fixed message, `Authentication Failed`, and no path, so a client cannot tell a missing token from an expired or tampered one. The exact reason is only in the gateway log (`response_code_details` in the 401 access log below). The first version used `%LOCAL_REPLY_BODY%` (Envoy's reason) and the path.

```yaml
localReplies:
  mappers:
    - filter: { statusCodeFilter: { op: EQ, value: 401 } }
      headers:
        set: [{ name: x-auth-error, value: jwt }]
      bodyFormatOverride:
        json:
          error: unauthorized
          message: "Authentication Failed"   # fixed: the reason stays in the log
          status: "%RESPONSE_CODE%"
          request_id: "%REQ(X-REQUEST-ID)%"   # no path
```

Before and after, request without a token:

```
# before                                   # after
HTTP/1.1 401 Unauthorized                  HTTP/1.1 401 Unauthorized
www-authenticate: Bearer realm="..."       www-authenticate: Bearer realm="..."
content-type: text/plain                   x-auth-error: jwt
                                           content-type: application/json
Jwt is missing
                                           {"error":"unauthorized",
                                            "message":"Authentication Failed",
                                            "request_id":"1b8e2c89-...","status":401}
```

| Case | Result |
|---|---|
| no token, garbage, tampered, unknown issuer | 401 JSON, same body for all: `message: Authentication Failed`, `request_id`, no `path` |
| valid token | 200 from the backend, unchanged |
| backend 401 (`httpbin /status/401`) | unchanged: backend headers, no `x-auth-error`, has `x-envoy-upstream-service-time` |
| gateway 404 (no route) | unchanged, because the mapper matches only 401 |

So the mapper changes only replies that kgateway generates. A 401 from an app keeps its own format, and `x-auth-error` marks a gateway 401.

Notes:
- `bodyFormatOverride.contentType` is documented in the CRD as not taking effect yet ("due to a bug in Envoy"). JSON format already sends `content-type: application/json`.
- The policy is gateway-wide (`targetRefs` kind `Gateway`), so it covers 401s on every route.
- The body copies no specific existing API format. Change the `json` fields to match the response that clients expect today.

### 401 access log (task 6, part 2)

The same `ListenerPolicy` adds an `accessLog` entry with `filter.statusCodeFilter` `EQ 401` and a JSON `fileSink` on `/dev/stdout`. Every 401 writes one line on the proxy log, and other codes write nothing. Field names come from `kubectl explain listenerpolicy.spec.default.httpSettings.accessLog` and the kgateway [access logging](https://kgateway.dev/docs/envoy/latest/security/access-logging/) docs.

```yaml
accessLog:
  - filter: { statusCodeFilter: { op: EQ, value: 401 } }
    fileSink:
      path: /dev/stdout
      jsonFormat:
        time: "%START_TIME%"
        response_code: "%RESPONSE_CODE%"
        response_code_details: "%RESPONSE_CODE_DETAILS%"
        client_ip: "%DOWNSTREAM_REMOTE_ADDRESS_WITHOUT_PORT%"
        path: "%PATH(NQ)%"
        request_id: "%REQ(X-REQUEST-ID)%"
        upstream_host: "%UPSTREAM_HOST%"
        # plus method, authority, response_flags, route_name
```

Results (`make test-401`, all checks pass):

| Request | `response_code_details` | `upstream_host` |
|---|---|---|
| no token | `jwt_authn_access_denied{Jwt_is_missing}` | `null` |
| garbage token | `jwt_authn_access_denied{Jwt_is_not_in_the_form_of_Header.Payload.Signature_with_two_dots_and_3_sections}` | `null` |
| backend 401 (`httpbin /status/401`) | `via_upstream` | pod IP:port |
| valid token, 200 | no line | |

So a gateway 401 is identified by `response_code_details` starting with `jwt_authn_` and an empty upstream. A backend 401 has `via_upstream`. The test also checks that the query string and the token never appear in the log.

Notes:
- `%PATH(WQ)%` (the default) logs the query string. The lab first used it and logged `?secret=x`. `%PATH(NQ)%` drops it.
- Lines show up after about a second, because Envoy buffers the file sink.
- `client_ip` is the TCP peer. Behind `kubectl port-forward` it is `127.0.0.1`. Behind a load balancer it is the LB, unless the source IP is preserved.
- Missing values are JSON `null`, not `"-"`, when the operator is the whole value.

### Default closed, public routes by label

JWT moved from one policy per route to one policy on the Gateway. The developer marks a route public with a label on the `HTTPRoute`.

- `TrafficPolicy jwt-default` (platform, `kgateway-system`) has `targetRefs` on the Gateway `http` and `jwtAuth.extensionRef: jwt`. It turns JWT on for every route.
- `TrafficPolicy jwt-public-by-label` (platform, one per app namespace) has `targetSelectors` for HTTPRoutes with `kgw-lab/auth: public`, and `jwtAuth.disable: {}`.
- The developer adds `kgw-lab/auth: public` to the route's `metadata.labels`.

Results (`make test-auth-label`, all other suites still pass):

| Case | Result |
|---|---|
| route labeled `public`, no token | 200 |
| route without the label, no token | 401 |
| new route, no label, no extra policy | 401 (closed by default) |
| label added / removed | 200 / 401, about 0.16 s after `kubectl label` (4 routes) |
| label value `Public` (typo) | 401, stays closed |
| route public but pod still labeled for ext_authz | 403 `no usable token` from the sidecar |

Public at the edge (route label) and ext_authz (pod label) are separate decisions. The kgateway docs show `jwtAuth.disable` with `targetRefs`. The lab shows it also works through `targetSelectors`. The CRD warns against `targetSelectors` when reconciliation time is critical with many policies, so that needs measuring at real scale.

### Audience: checked in ext_authz, not in the providers

The IdP in the target setup is owned by another team, and its audiences change. So the providers have no `audiences`, and the gateway checks only signature, `iss` and `exp`. The audience is checked per API by the authorizer in the mesh ([ext-authz.md](ext-authz.md)).

Tested with `client-c`, a client in realm `issuer-a` whose tokens carry `aud: other-app`:

| Setup | `client-c` on `invoices` |
|---|---|
| `audiences: [kgw-lab]` in the provider (before) | 403 at the gateway, `Audiences in Jwt are not allowed` |
| no `audiences` (now) | passes the gateway, 403 from ext_authz, `audience not accepted for api` |

A wrong audience is now a 403 from the sidecar, not a gateway reply, so it does not appear in the gateway 401 log. A protected route to a workload without the ext_authz label accepts tokens for any audience (see ext-authz.md, "Design risk").

### External IdP over HTTPS (private CA)

A second Keycloak runs **outside the cluster**, over HTTPS, with a certificate from a private CA. It is added as a third provider in the same `GatewayExtension`, next to the in-cluster ones.

![JWT with in-cluster and external IdP](diagrams/jwt-external-idp-tls.png)

| Resource | Purpose |
|---|---|
| `Backend` (`type: Static`, host and port of the IdP) | where the gateway proxy fetches the JWKS. The provider's `jwks.remote.backendRef` points to it (`kind: Backend`, `group: gateway.kgateway.dev`). |
| `BackendConfigPolicy` on that `Backend` | turns on TLS to the IdP: `sni`, `secretRef` to a Secret with the CA in `ca.crt`, `verifySubjectAltNames` |
| Secret with `ca.crt` | the private root CA, in the gateway namespace |

Fields checked with `kubectl explain` and the kgateway docs ([Remote JWKS](https://kgateway.dev/docs/envoy/latest/security/jwt/simple/basic/), [Backend TLS](https://kgateway.dev/docs/envoy/latest/security/backend-tls/), API reference "TLS": exactly one trust source).

Results (10 checks, all passed):

| Case | Result |
|---|---|
| valid token from the external IdP | 200 |
| token from the in-cluster IdP | 200, unchanged |
| external token, tampered signature | 401 `Jwt verification fails` |
| external token, `iss` with an extra trailing slash | 401 `Jwt issuer is not configured` |
| wrong CA in the Secret | 401 `Jwks remote fetch is failed`, in-cluster tokens still 200 |
| external IdP stopped | 401 `Jwks remote fetch is failed`, in-cluster tokens still 200 |
| external IdP back | 200 |
| Secret without `ca.crt`, `verifySubjectAltNames` set | policy `Accepted=False` (`a root_ca must be provided if verify_subject_alt_name is not empty`), tokens 401 |

Notes:
- The gateway proxy caches the JWKS (5 minutes when `cacheDuration` is not set). After a successful fetch, a wrong CA or an IdP outage only shows up when the cache expires or the proxy restarts. The test restarts the proxy before each failure case.
- A failing IdP only affects its own provider.
- The kgateway docs say a Secret without `ca.crt` means TLS without verifying the certificate. With `verifySubjectAltNames` set, the policy is rejected instead, which fails safe.

### Not tested yet

| Case | Why |
|---|---|
