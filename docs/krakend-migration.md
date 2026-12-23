# KrakenD to kgateway migration

Status: design based on the official docs, not tested in the lab yet. Tasks 5, 6 and 9 in [PLAN.md](PLAN.md) test it.

## Scope

KrakenD, the edge gateway, is replaced by kgateway. The Istio ext_authz layer stays as it is:

- `meshConfig.extensionProviders` entry of type `envoyExtAuthzHttp`.
- `AuthorizationPolicy` with `action: CUSTOM`, scoped to specific services.

## Where the check runs

Diagram and comparison: [phase1-ext-authz.md](phase1-ext-authz.md).

| Mode | Policy scope | Enforced by |
|------|--------------|-------------|
| Sidecar (`demo-sidecar`) | `selector.matchLabels` on workload labels | sidecar Envoy |
| Ambient (`demo-ambient`) | `targetRefs` to the waypoint Service or Gateway | waypoint (ztunnel is L4 only) |

## JWT: prod pattern (every route needs a JWT)

In KrakenD, every published route uses the JWT validator, and no route is public. In kgateway, that is one `GatewayExtension` plus one `TrafficPolicy` that targets the Gateway:

```yaml
apiVersion: gateway.kgateway.dev/v1alpha1
kind: GatewayExtension
metadata:
  name: jwt
  namespace: kgateway-system
spec:
  jwt:
    providers:
      - name: main
        issuer: <issuer from the KrakenD config>
        forwardToken: true        # keep Authorization for the sidecar ext_authz check
        jwks:
          remote: {}              # fill from the KrakenD jwk_url, field names in the kgateway API reference
---
apiVersion: gateway.kgateway.dev/v1alpha1
kind: TrafficPolicy
metadata:
  name: jwt
  namespace: kgateway-system      # must match the Gateway's namespace
spec:
  targetRefs:
    - group: gateway.networking.k8s.io
      kind: Gateway
      name: <gateway name>
  jwtAuth:
    extensionRef:
      name: jwt                   # same namespace as the policy
```

- The default `validationMode` is `Strict`, so a request without a valid token gets a 401. Do not use `AllowMissing` or `AllowMissingOrFailed`. Both let requests through without authentication.
- The policy covers every route on the Gateway, including the `HTTPRoute`s in `prod`. A new route is protected as soon as it attaches.
- If the `TrafficPolicy` is in a different namespace from the Gateway, the controller ignores it and requests return 200. Check that both resources show `Accepted`.
- The `jwks.remote` fields are not filled in yet. Copy them from the kgateway API reference when the manifest is written, and verify them with `kubectl explain`.

Sources: kgateway.dev/docs/envoy/latest/security/jwt/simple/basic/, kgateway.dev/docs/envoy/latest/reference/api/ (`ValidationMode`, `JWTProvider`).

## 401: custom JSON and SIEM logging

Two `ListenerPolicy` settings on the Gateway, both from the kgateway OSS docs:

- **Response:** `localReplies.mappers` with `statusCodeFilter` 401 and `bodyFormatOverride.json`, plus a header such as `x-auth-error`. The body copies the current KrakenD 401, so clients see no change. This only covers replies that kgateway generates itself. The ext_authz 403 comes from the `prod` sidecar and is not changed here.
- **Logging:** `accessLog` with `fileSink` (`/dev/stdout`, `jsonFormat`) or `openTelemetry`, and a `statusCodeFilter`. The log shipper sends the lines to the SIEM, which counts them. Log the response code, `%RESPONSE_CODE_DETAILS%`, client IP, path and request ID. Do not log `Authorization`.
- **Gateway 401 vs backend 401:** a JWT reject is a local reply, so it has no upstream host. The details field names the JWT filter. Verify both in lab.

Sources: kgateway.dev/docs/envoy/latest/traffic-management/local-replies/, kgateway.dev/docs/envoy/latest/security/access-logging, kgateway.dev/docs/envoy/latest/reference/api/ (`LocalReplyConfig`, `AccessLog`, `StatusCodeFilter`).

## Checks during migration

- KrakenD validated the JWT. kgateway now does this with a `GatewayExtension` (`jwt.providers`) and a `TrafficPolicy`. Set `forwardToken: true`, because kgateway strips the token by default.

- `includeRequestHeadersInCheck` lists every header the authz service reads, and kgateway forwards them unchanged (including `Authorization`).
- In ambient mode, kgateway routes through the Service or waypoint, not straight to pods. Otherwise the waypoint policy is skipped.
- Logic KrakenD handled besides routing (rate limiting, header rewrites, aggregation) moves to `HTTPRoute` filters or a `TrafficPolicy`.

## To do

- Verify field names against istio.io docs.
- Add the manifests, the tests (allow 200, deny 403, no-check on an unlabeled service) and a KrakenD config to kgateway resource mapping.
