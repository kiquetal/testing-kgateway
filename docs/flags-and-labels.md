# Flags and labels used in the lab

What was set, what was left at its default, and why. Checked on minikube `kgw`, 2026-12-24: `helm get values kgateway` shows no user-supplied values (`null`), and the controller env has only the chart's defaults.

## Summary

The whole lab runs with a **default kgateway install**. JWT, the custom 401, path routing and mTLS to the sidecars need no kgateway Helm value or controller flag. The mTLS comes from **one Istio label** on the gateway namespace.

## Labels we set

| Label | On | Why we need it | What happens without it (tested) |
|---|---|---|---|
| `istio.io/dataplane-mode=ambient` | namespace `kgateway-system` | puts the gateway proxy in the ambient mesh. ztunnel then carries its traffic to the sidecar pods over HBONE mTLS, with the identity `spiffe://cluster.local/ns/kgateway-system/sa/http` | with `PeerAuthentication` STRICT in `demo-sidecar`: **503**, because the sidecar refuses plaintext. With PERMISSIVE: 200, but plaintext and no caller identity |
| `istio-injection=enabled` | namespace `demo-sidecar` | Istio injects a sidecar into the app pods (`2/2`), like an existing sidecar mesh | no sidecar, so no STRICT mTLS and no `CUSTOM` ext_authz check in the pod |
| `kgw-lab/expose=true` | namespace `demo-sidecar` | the Gateway listener uses `allowedRoutes.namespaces.from: Selector` on this label, so only labeled namespaces can attach routes | the `HTTPRoute` is not accepted by the Gateway (the default `Same` allows only `kgateway-system`) |

## kgateway flags we did not set

| Setting (Helm value / env) | Default | Why we did not need it |
|---|---|---|
| `KGW_ENABLE_ISTIO_AUTO_MTLS` | off | the alternative way to get mTLS: it injects an `istio-proxy` sidecar into the gateway pod. The ambient label above already gives mTLS, so it is not needed |
| `waypoint.enabled` (`KGW_INGRESS_USE_WAYPOINTS`) | off (changed from on to off in 2.5) | only needed when a backend uses an Istio **waypoint** and has `istio.io/ingress-use-waypoint=true`. Our apps use sidecars, and the sidecar runs ext_authz, so there is no waypoint |
| `KGW_ENABLE_ISTIO_INTEGRATION` | off | only needed for Istio `ServiceEntry` backends. None used |
| `controller.replicaCount` | 1 | no controller HA needed in a lab |
| `validation.level` (`KGW_VALIDATION_MODE`) | `standard` | invalid routes become a 500 and the rest still applies. Fine for the lab |
| ReferenceGrant mode | `PERMISSIVE` | allows a `TrafficPolicy` in `demo-sidecar` to reference the `GatewayExtension` in `kgateway-system` without a grant. `STRICT` would need one |

## Istio labels we did not set

| Label | Why not |
|---|---|
| `istio.io/use-waypoint` | no waypoint: with sidecars, the app pod's sidecar runs L7 policy |
| `istio.io/ingress-use-waypoint` | only for ingress traffic to a waypoint. Without a waypoint it does nothing |
| `istio.io/dataplane-mode=ambient` on `demo-sidecar` | the apps stay in sidecar mode on purpose. If a pod has both, the sidecar takes precedence (Istio docs) |

## Other things set that are not flags

| Item | Why |
|---|---|
| `ReferenceGrant` in `keycloak` | the JWT `GatewayExtension` in `kgateway-system` uses the Keycloak Service in another namespace for the JWKS. The default `PERMISSIVE` mode still checks this reference |
| `KC_HOSTNAME` on Keycloak | a fixed URL, so the token `iss` is the same however the token was requested |

## When the defaults are no longer enough

| You move to... | Then set |
|---|---|
| an app in ambient mode with ext_authz on a waypoint | the waypoint, `istio.io/use-waypoint`, `istio.io/ingress-use-waypoint=true` on the Service, and kgateway `waypoint.enabled: true`. Without the last two, kgateway traffic **skips the waypoint and the ext_authz check** |
| a gateway that must not be in the ambient mesh | `KGW_ENABLE_ISTIO_AUTO_MTLS=true` for mTLS through a gateway sidecar |
| several teams sharing a gateway | ReferenceGrant mode `STRICT`, and controller replicas above 1 |

Sources: kgateway.dev Helm reference and release notes 2.5, kgateway.dev ambient and sidecar ingress guides, istio.io waypoint docs, `helm get values` and the controller env on the cluster.
