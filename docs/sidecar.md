# Sidecar path (task 3)

> The manifests, scripts and tests named on this page are in the lab's private repo. This page documents the setup and the results.

kgateway in `kgateway-system` routes to httpbin in `demo-sidecar`. `demo-sidecar` stands in for `apps`: sidecar injection, STRICT mTLS.

```sh
make deploy-sidecar
make test-sidecar
```

## Resources

| Resource | Namespace | Notes |
|---|---|---|
| `Gateway` `http` | `kgateway-system` | listener HTTP 8080, `allowedRoutes.namespaces.from: Selector` on `kgw-lab/expose=true` |
| Namespace `demo-sidecar` | | labels `istio-injection=enabled`, `kgw-lab/expose=true` |
| `httpbin` Deployment + Service (port 8000) | `demo-sidecar` | pod 2/2: app + `istio-proxy` |
| `HTTPRoute` `httpbin` | `demo-sidecar` | host `sidecar.example.com`, `parentRefs` to the Gateway; same namespace as the Service, so no `ReferenceGrant` |
| `PeerAuthentication` `default` | `demo-sidecar` | `STRICT` |
| Label `istio.io/dataplane-mode=ambient` | `kgateway-system` | puts the gateway proxy in the ambient mesh |

The `kgateway-system` namespace holds only the kgateway controller and the gateway proxy named `http`. It does not run httpbin. See [architecture.md](architecture.md) for the diagrams.

## Results (2026-12-23, minikube kgw)

| Step | Result |
|---|---|
| Request through kgateway, PERMISSIVE mTLS | 200, no `X-Forwarded-Client-Cert`, so plaintext reached the sidecar |
| `PeerAuthentication` STRICT, gateway outside the mesh | 503, the sidecar rejects plaintext |
| Label `kgateway-system` ambient | 200, `X-Forwarded-Client-Cert` `URI=spiffe://cluster.local/ns/kgateway-system/sa/http` |
| ztunnel workloads | gateway pod and httpbin both listed with protocol `HBONE` |

What this shows for the migration (case 3):

- The ambient-labeled gateway reaches a sidecar pod over mTLS. ztunnel carries the traffic and the sidecar accepts it under STRICT.
- The caller identity that policies in `apps` see is `spiffe://cluster.local/ns/kgateway-system/sa/http`, not the service account of the previous API gateway.
- Right after the label is added, the first requests can still fail with 503 for a few seconds. The test retries.

ext_authz on this namespace: [ext-authz.md](ext-authz.md). Not tested yet: the 401 access log (task 6).
