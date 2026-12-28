# Architecture

Diagrams for the lab. Sources are the `.drawio` files next to each PNG (`scripts/export-drawio.sh` re-exports them).

## Istio ingress + API gateway vs kgateway

![Istio ingress gateway vs kgateway](diagrams/kgateway-vs-istio-ingress.png)

The Istio ingress gateway, the Istio `Gateway` and `VirtualService`, and the separate API gateway are replaced by kgateway with a Gateway API `Gateway` and `HTTPRoute`. Sidecars and the `CUSTOM` ext_authz policy stay as they are.

## kgateway in ambient mode in front of sidecar workloads

![Case 3](diagrams/phase1-case3-ambient-edge-sidecar-workloads.png)

The gateway namespace joins the ambient mesh, so ztunnel carries its traffic to the sidecar pods over HBONE mTLS. Tested in [sidecar.md](sidecar.md).

## ext_authz: sidecar vs ambient

![ext_authz sidecar vs ambient](diagrams/phase1-ext-authz.png)

With sidecars, the app pod's sidecar runs the check. In ambient mode, the waypoint runs it. The sidecar case is tested in [ext-authz.md](ext-authz.md). The ambient path is not built in the lab yet.

## ext_authz on demo-sidecar (tested)

![ext_authz tested on demo-sidecar](diagrams/ext-authz-sidecar-tested.png)

The flow as tested in the lab: kgateway validates the JWT and forwards it. The `invoices-api` sidecar then sends a check request to the Go authorizer, which decides from the JWT `aud` (per API), then `azp` and the path (200 = allow, any other code = deny). Details in [ext-authz.md](ext-authz.md).

## JWKS from an external IdP over TLS

![External IdP TLS](diagrams/jwt-external-idp-tls.png)

Tested: an in-cluster IdP over HTTP and an external IdP over HTTPS with a private CA, side by side in one `GatewayExtension`. The external one needs a `Backend` and a `BackendConfigPolicy` with one trust source. Results in [jwt-gateway.md](jwt-gateway.md#external-idp-over-https-private-ca).
