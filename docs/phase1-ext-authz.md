# Phase 1: ext_authz with kgateway, sidecar vs ambient

kgateway replaces KrakenD at the edge. The Istio ext_authz layer (HTTP provider, `AuthorizationPolicy` with `action: CUSTOM`) is not changed.

![Sidecar vs ambient ext_authz flow](diagrams/phase1-ext-authz.png)

Source: [diagrams/phase1-ext-authz.drawio](diagrams/phase1-ext-authz.drawio). Regenerate the PNG with `scripts/export-drawio.sh docs/diagrams/phase1-ext-authz.drawio` (needs Docker).

## Sidecar (`demo-sidecar`, current setup)

1. The client calls kgateway. An `HTTPRoute` replaces the KrakenD endpoint.
2. kgateway sends the request to the service over Istio mTLS. An `istio-proxy` container is injected into the gateway pod when the kgateway controller runs with `KGW_ENABLE_ISTIO_AUTO_MTLS=true`.
3. The `istio-proxy` sidecar in the pod matches the `CUSTOM` policy (`selector.matchLabels`) and makes an HTTP check against the ext-authz service.
4. If the check allows the request, it reaches the app. Otherwise the client gets the authz service's deny response.

## Ambient (`demo-ambient`)

1. The client calls kgateway, as above.
2. kgateway sends the request to the Service, not to pod IPs. By default, ingress traffic skips the waypoint, even when `istio.io/use-waypoint` is set. The Service (or the namespace) needs the label `istio.io/ingress-use-waypoint=true` (Istio 1.25 or later).
3. The `kgateway-system` namespace is labeled `istio.io/dataplane-mode=ambient`, so the ztunnel on the gateway's node intercepts the traffic and carries it over HBONE mTLS. ztunnel is L4 only and cannot call an HTTP authz service.
4. The waypoint Envoy matches the `CUSTOM` policy (attached with `targetRefs`) and makes the HTTP check.
5. If the check allows the request, it reaches the app, which has no sidecar.

## Differences

| | Sidecar | Ambient |
|---|---|---|
| Check enforced by | sidecar Envoy in the app pod | waypoint Envoy |
| Policy scope | `selector.matchLabels` | `targetRefs` to the waypoint or a Service that uses it. An L7 policy matched by a selector is enforced by ztunnel as DENY. |
| Gateway to mesh mTLS | `istio-proxy` in the gateway pod (`KGW_ENABLE_ISTIO_AUTO_MTLS=true`) | `kgateway-system` labeled `istio.io/dataplane-mode=ambient` |
| Reaching the check | Service, sidecar terminates mTLS | Service labeled `istio.io/ingress-use-waypoint=true`, never pod IPs |
| `extensionProviders` and authz service | unchanged | unchanged |

## What changes from KrakenD

Only the edge changes. Check these when moving:

- `includeRequestHeadersInCheck` lists every header the authz service reads, and kgateway forwards them unchanged (including `Authorization`).
- Anything KrakenD did besides routing (header rewrites, rate limits, path rewrites) moves to `HTTPRoute` filters or a `TrafficPolicy`.
- Rules that match on the caller's identity (`source.principals`, `source.namespaces`) must allow kgateway's identity, because it runs outside the mesh.

See also [krakend-migration.md](krakend-migration.md) and task 9 in [PLAN.md](PLAN.md).

## Sources checked (2026-12-23)

- Istio, External Authorization: `envoyExtAuthzHttp` fields `service`, `port`, `includeRequestHeadersInCheck`, and `CUSTOM` with `selector.matchLabels` (istio.io/latest/docs/tasks/security/authorization/authz-custom/).
- Istio, waypoint usage: policies attach to a waypoint with `targetRefs`, ztunnel cannot enforce L7 policies, and ingress traffic skips the waypoint unless `istio.io/ingress-use-waypoint=true` is set (istio.io/latest/docs/ambient/usage/waypoint/).
- kgateway, ambient ingress: `kgateway-system` is labeled `istio.io/dataplane-mode=ambient` and ztunnel intercepts the gateway's traffic (kgateway.dev/docs/envoy/latest/integrations/istio/ambient/ambient-ingress/).
- kgateway, sidecar ingress: `KGW_ENABLE_ISTIO_AUTO_MTLS` injects `istio-proxy` and `sds` into the gateway proxy (kgateway.dev/docs/envoy/latest/integrations/istio/sidecar/ingress/).

Not yet verified in the cluster: the `targetRefs` form for a `CUSTOM` policy on the waypoint and the `includeRequestHeadersInCheck` forwarding. Task 9 tests both.
