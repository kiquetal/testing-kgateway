# KrakenD to kgateway migration

Status: outline. Filled in by task 9 in [PLAN.md](PLAN.md).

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

## Checks during migration

- KrakenD validated the JWT. kgateway now does this with a `GatewayExtension` (`jwt.providers`) and a `TrafficPolicy`. Set `forwardToken: true`, because kgateway strips the token by default.

- `includeRequestHeadersInCheck` lists every header the authz service reads, and kgateway forwards them unchanged (including `Authorization`).
- In ambient mode, kgateway routes through the Service or waypoint, not straight to pods. Otherwise the waypoint policy is skipped.
- Logic KrakenD handled besides routing (rate limiting, header rewrites, aggregation) moves to `HTTPRoute` filters or a `TrafficPolicy`.

## To do

- Verify field names against istio.io docs.
- Add the manifests, the tests (allow 200, deny 403, no-check on an unlabeled service) and a KrakenD config to kgateway resource mapping.
