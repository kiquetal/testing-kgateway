# Changes in `kgateway-system` (task 3)

What task 3 added to the `kgateway-system` namespace, why, and how to undo it. Checked on minikube `kgw`, 2026-12-23.

## There is no httpbin in `kgateway-system`

The app is httpbin, and it runs only in `demo-sidecar`. The objects named `http` in `kgateway-system` belong to the **gateway proxy**, the Envoy that kgateway creates for the `Gateway` resource named `http`. The name `http` comes from the Gateway, and it means the listener protocol, not httpbin. kgateway's own docs name their sample Gateway `http` in the same way.

## The two pods in `kgateway-system`

| Pod | Container, image | Role | Carries client traffic? |
|---|---|---|---|
| `kgateway-...` | `controller`, `kgateway:v2.5.3` | **Control plane.** Watches `Gateway`, `HTTPRoute` and kgateway policies, builds Envoy config, and serves it over xDS on Service `kgateway` port `9977` (`grpc-xds`). Installed once by Helm (task 2). | no |
| `http-...` | `kgateway-proxy`, `envoy-wrapper:v2.5.3` | **Data plane.** The Envoy for `Gateway/http`. Created by the controller when the Gateway was applied. Its config points to `kgateway.kgateway-system.svc.cluster.local` for xDS. | yes |

```
                    kubectl apply (Gateway, HTTPRoute, policies)
                                   |
                                   v
                         +-------------------+
                         | Kubernetes API    |
                         +-------------------+
                                   | watch
                                   v
  kgateway-system        +-------------------+
                         | pod kgateway      |   control plane
                         | (controller)      |   - creates deploy/svc/sa/cm "http" for Gateway/http
                         +-------------------+   - serves Envoy config (xDS, port 9977)
                                   | xDS config only, no client traffic
                                   v
  client --> svc/http -->+-------------------+
             :8080       | pod http          |   data plane (Envoy)
                         | (kgateway-proxy)  |   - listener 8080, routes, later JWT
                         +-------------------+
                                   | ztunnel, HBONE mTLS
                                   v
  demo-sidecar           +-------------------+
                         | pod httpbin       |
                         | app + istio-proxy |
                         +-------------------+
```

Each new `Gateway` gets its own proxy deployment. One controller serves all of them.

## Old world vs new world

![Istio ingress gateway vs kgateway](diagrams/kgateway-vs-istio-ingress.png)

Source: [diagrams/kgateway-vs-istio-ingress.drawio](diagrams/kgateway-vs-istio-ingress.drawio). Red dashed boxes are removed at cutover, green boxes are new, yellow boxes are unchanged.

The old setup uses Istio's own APIs: an Istio `Gateway` and a `VirtualService`. The new one uses the Kubernetes Gateway API: a `Gateway` and an `HTTPRoute`. Both kinds are called `Gateway`, but they are different resources from different API groups:

| Kind | API group | Used by |
|---|---|---|
| `Gateway` | `networking.istio.io/v1` | old world, configures the Istio ingress gateway pods |
| `Gateway` | `gateway.networking.k8s.io/v1` | new world, kgateway (and Istio waypoints) |

Both are installed in this cluster. `kubectl get gateway` is ambiguous here, so always use the full name:

```sh
kubectl get gateways.networking.istio.io -A        # old: Istio Gateway
kubectl get gateways.gateway.networking.k8s.io -A  # new: Gateway API (kgateway)
kubectl get virtualservices -A                     # old routes
kubectl get httproutes -A                          # new routes
```

### Old world (existing setup)

```
                        istiod (istio-system)
                          | xDS config
                          v
  client --> LB --> istio ingress gateway pods       <- installed separately (Helm/istioctl),
                    (Envoy, label e.g. istio=ingressgateway)   always running
                          ^
                          | Gateway (networking.istio.io)
                          |   spec.selector: picks the pods by label
                          |   spec.servers: ports, hosts, TLS
                          |
                          | VirtualService
                          |   spec.gateways: [<ns>/<gateway>]
                          |   spec.hosts, spec.http[].route[].destination
                          v
                    KrakenD (apps, sidecar)  -- JWT validation
                          |
                          v
                    services (apps, sidecar, CUSTOM ext_authz)
```

### New world (case 3)

```
                        kgateway controller (kgateway-system)
                          | xDS config
                          v
  client --> LB --> svc/http --> pod http (Envoy)    <- created by the controller
                          ^                             from the Gateway resource
                          |
                          | Gateway (gateway.networking.k8s.io)
                          |   spec.gatewayClassName: kgateway
                          |   spec.listeners: port, protocol, allowedRoutes
                          |
                          | HTTPRoute (in apps)
                          |   spec.parentRefs: kgateway-system/http
                          |   spec.hostnames, spec.rules[].backendRefs
                          |
                          | GatewayExtension + TrafficPolicy  -- JWT validation (task 5)
                          v
                    services (apps, sidecar, CUSTOM ext_authz, unchanged)
```

### Field mapping

| Old (Istio API) | New (Gateway API + kgateway) |
|---|---|
| istiod configures the ingress pods | kgateway controller configures the `http` pods |
| ingress gateway Deployment, installed separately and selected by label (`Gateway.spec.selector`) | proxy Deployment created per `Gateway`, chosen by `gatewayClassName: kgateway` |
| `Gateway.spec.servers[].port`, `hosts`, `tls` | `Gateway.spec.listeners[].port`, `protocol`, `hostname`, `tls` |
| `VirtualService.spec.gateways` | `HTTPRoute.spec.parentRefs` |
| `VirtualService.spec.hosts` | `HTTPRoute.spec.hostnames` |
| `VirtualService.spec.http[].match` | `HTTPRoute.spec.rules[].matches` |
| `VirtualService.spec.http[].route[].destination` | `HTTPRoute.spec.rules[].backendRefs` |
| any namespace can bind to a gateway by name | the listener's `allowedRoutes` decides which namespaces may attach (here `kgw-lab/expose=true`) |
| JWT in KrakenD | `GatewayExtension` + `TrafficPolicy` on the Gateway |

### Check before deleting the old VirtualServices

Istio docs: "A single VirtualService is used for sidecars inside the mesh as well as for one or more gateways." If a VirtualService in apps lists `mesh` in `spec.gateways` (or has no `gateways` field, which means `mesh`), it also changes routing between pods inside the mesh, not only at the edge. Removing it changes that in-mesh routing too. Check each one:

```sh
kubectl get virtualservices -A -o custom-columns=NS:.metadata.namespace,NAME:.metadata.name,GATEWAYS:.spec.gateways
```

Sources: istio.io/latest/docs/reference/config/networking/gateway/, istio.io/latest/docs/reference/config/networking/virtual-service/, kgateway.dev/docs/envoy/latest/install/sample-app/. Pod roles, the xDS port and the ownerReferences were checked in the cluster. The old-world diagram shows the usual Istio install. Your ingress namespace and labels may differ.

## What was added

Task 3 made two changes:

1. **A label on the namespace:** `istio.io/dataplane-mode=ambient`, set by `scripts/deploy-sidecar.sh`.
2. **One resource:** `Gateway` `http` (`manifests/common/gateway.yaml`).

The kgateway controller created the rest from the Gateway. Each of these objects has an `ownerReference` to `Gateway/http`:

| Object | Created by | Purpose |
|---|---|---|
| `Gateway/http` | us (`manifests/common/gateway.yaml`) | listener HTTP 8080; routes attach only from namespaces labeled `kgw-lab/expose=true` |
| `deployment/http` | kgateway controller | the gateway proxy pod (container `kgateway-proxy`, image `envoy-wrapper:v2.5.3`). Client traffic goes through it. |
| `service/http` | kgateway controller | type `LoadBalancer`, port 8080. On minikube the external IP stays `<pending>`, so the tests use `kubectl port-forward svc/http`. |
| `serviceaccount/http` | kgateway controller | identity of the gateway proxy. In the mesh it is `spiffe://cluster.local/ns/kgateway-system/sa/http`, which is the caller that `apps` policies will see. |
| `configmap/http` | kgateway controller | proxy configuration for the `http` deployment |

Other objects in the namespace were not added by task 3:

| Object | Origin |
|---|---|
| `deployment/kgateway`, `service/kgateway`, `serviceaccount/kgateway` | the kgateway control plane, from the Helm install in task 2 |
| `secret/sh.helm.release.v1.*` | Helm release records from task 2 |
| `secret/oauth2-hmac-secret` | created by kgateway, already there before task 3 |
| `configmap/istio-ca-root-cert`, `configmap/istio-ca-crl` | created by istiod (label `istio.io/config=true`); `istio-ca-root-cert` exists in every namespace |
| `configmap/kube-root-ca.crt`, `serviceaccount/default` | Kubernetes defaults, present in every namespace |

## Why the ambient label

`demo-sidecar` has a STRICT `PeerAuthentication`, so its sidecars reject plaintext. Without the label, the gateway proxy sends plaintext and gets a 503. With the label, the node's ztunnel carries the gateway's traffic over HBONE mTLS, and the request returns 200. The kgateway ambient ingress docs describe this label for the gateway namespace.

| Gateway namespace | `demo-sidecar` mTLS | Result |
|---|---|---|
| no label | PERMISSIVE | 200, plaintext, no `X-Forwarded-Client-Cert` |
| no label | STRICT | 503 |
| `istio.io/dataplane-mode=ambient` | STRICT | 200, caller `spiffe://cluster.local/ns/kgateway-system/sa/http` |

The label covers every pod in the namespace, including the kgateway controller. ztunnel now lists both `http` and `kgateway` pods with protocol `HBONE`.

## Backup

Before writing this page, the live state was exported to `.tmp/backup/`. That folder is gitignored and not committed, because it holds cluster-specific data.

| File | Content |
|---|---|
| `ns-kgateway-system.yaml` | namespace with its labels |
| `gateway-http.yaml` | the `Gateway` as stored in the cluster, with status |
| `generated-by-gateway-http.yaml` | the deployment, service and service account generated for the Gateway |
| `kgateway-system-objects.txt` | list of all deployments, services, service accounts, configmaps and secrets in the namespace |

The source of truth for what we applied stays in git: `manifests/common/gateway.yaml` and `scripts/deploy-sidecar.sh`.

## How to undo

Not run. These commands are for reference only.

```sh
# remove the gateway; the controller removes deployment/service/serviceaccount/configmap "http"
kubectl -n kgateway-system delete gateway http

# take the namespace out of the ambient mesh
kubectl label ns kgateway-system istio.io/dataplane-mode-
```

Removing only the label while `demo-sidecar` is STRICT makes requests through kgateway fail with 503 again.
