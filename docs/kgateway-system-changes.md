# Changes in `kgateway-system` (task 3)

What task 3 added to the `kgateway-system` namespace, why, and how to undo it. Checked on minikube `kgw`, 2026-12-23.

## There is no httpbin in `kgateway-system`

The app is httpbin, and it runs only in `demo-sidecar`. The objects named `http` in `kgateway-system` belong to the **gateway proxy**, the Envoy that kgateway creates for the `Gateway` resource named `http`. The name `http` comes from the Gateway, and it means the listener protocol, not httpbin. kgateway's own docs name their sample Gateway `http` in the same way.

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
| `serviceaccount/http` | kgateway controller | identity of the gateway proxy. In the mesh it is `spiffe://cluster.local/ns/kgateway-system/sa/http`, which is the caller that `prod` policies will see. |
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
