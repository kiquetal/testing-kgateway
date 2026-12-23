# Day 2: scaling kgateway

How the new edge scales with traffic. Sources are kgateway OSS docs only. Nothing here has been tested in the lab yet, except where it says so.

## What scales and why

```
                       control plane (no client traffic)
                 +--------------------------------------+
                 | kgateway controller  x N replicas    |  HA: leader election (default on)
                 | Helm: controller.replicaCount        |  PDB: controller.podDisruptionBudget
                 +--------------------------------------+
                                  | xDS config (:9977)
                                  v
                       data plane (all client traffic)
client --> LB --> svc/http --> +--------+ +--------+ +--------+
                               | http   | | http   | | http   |  scales with traffic:
                               | Envoy  | | Envoy  | | Envoy  |  HPA 2..N via GatewayParameters
                               +--------+ +--------+ +--------+  PDB, resources, spread
                                  |  JWT check in the proxy (JWKS cached)
                                  v
                         ztunnel (one per node)               scales with nodes
                                  | HBONE mTLS
                                  v
                    prod service pods (sidecar)               scale the apps as today
                                  | HTTP check, every request (also pod-to-pod)
                                  v
                    ext-authz service  x N replicas           scales with total traffic
```

| Component | Carries client traffic | Scales with | How |
|---|---|---|---|
| Gateway proxy (`deploy/http`) | yes | requests and connections at the edge | `GatewayParameters`: `horizontalPodAutoscaler`, or fixed `deployment.replicas` (not both) |
| kgateway controller | no | number of resources, not traffic | Helm `controller.replicaCount` (default 1); leader election is on by default |
| JWT validation | inside the proxy | proxy CPU | JWKS cache (`jwks.remote.cacheDuration`, default 5m); optional token `cache` on the provider |
| ztunnel | yes (gateway → prod hop) | nodes (DaemonSet) | watch its CPU on nodes that run gateway pods |
| `prod` sidecars | yes | app replicas | unchanged |
| ext-authz service | one check per request to a labeled service, including pod-to-pod calls | total traffic to labeled services | its own replicas, HPA and PDB; same as today with KrakenD |

## Data plane: proxy settings

The `Gateway` references a `GatewayParameters` resource through `spec.infrastructure.parametersRef`. kgateway then creates the HPA and PDB for the proxy Deployment.

```yaml
apiVersion: gateway.kgateway.dev/v1alpha1
kind: GatewayParameters
metadata:
  name: gw-params
  namespace: kgateway-system
spec:
  kube:
    horizontalPodAutoscaler:        # HPA created only when this field is present
      spec:
        minReplicas: 2
        maxReplicas: 10
        metrics:
          - type: Resource
            resource:
              name: cpu
              target: { type: Utilization, averageUtilization: 80 }
    podDisruptionBudget:            # PDB created only when this field is present
      spec:
        minAvailable: 1
---
kind: Gateway
apiVersion: gateway.networking.k8s.io/v1
metadata:
  name: http
  namespace: kgateway-system
spec:
  gatewayClassName: kgateway
  infrastructure:
    parametersRef:
      group: gateway.kgateway.dev
      kind: GatewayParameters
      name: gw-params
  listeners: [ ... ]
```

| `GatewayParameters.spec.kube` field | Use |
|---|---|
| `horizontalPodAutoscaler` | create an HPA that targets the proxy Deployment; needs `metrics-server` |
| `verticalPodAutoscaler` | create a VPA; needs the VPA controller |
| `podDisruptionBudget` | keep proxies available during node drains and upgrades |
| `deployment.replicas`, `deployment.strategy` | fixed replica count and rollout strategy; do not set `replicas` with an HPA |
| `envoyContainer.resources` | CPU and memory requests and limits; the HPA measures against the requests |
| `podTemplate` | affinity, tolerations, topology spread constraints, graceful shutdown |
| `service` | Service type, annotations, external traffic policy |

## Several proxies

Each `Gateway` gets its own proxy Deployment, and one controller serves all of them. Traffic can be split onto separate proxies that scale and fail independently.

```
                 kgateway controller
                  |               |
          Gateway public     Gateway partners
                  |               |
          deploy/public      deploy/partners      separate HPA, PDB, LB
                  \               /
                   prod services
```

## Control plane

| Helm value | Purpose |
|---|---|
| `controller.replicaCount` | run 2 or more controller replicas (default 1) |
| `controller.podDisruptionBudget` | PDB for the controller; it does not affect the proxies |
| `controller.leaderElection.leaseDuration` / `renewDeadline` / `retryPeriod` | tune for a slow API server (defaults 15s / 10s / 2s) |
| `controller.resources` | controller requests and limits |

## Open points (verify in lab)

| Question | How to check |
|---|---|
| Do proxies keep serving when the controller is down? Envoy usually keeps its last config, but the kgateway docs do not say so. | stop the controller (`kubectl scale deploy/kgateway --replicas=0`) while sending traffic, then restore it |
| Does the HPA scale the proxy? | install `metrics-server`, apply `GatewayParameters`, generate load, `kubectl get hpa -n kgateway-system` |
| How much load can it take? | not answerable on minikube; run a load test in a staging cluster with prod-like traffic |

## Sources

- kgateway.dev/docs/envoy/latest/setup/customize/configs/ (HPA, PDB examples)
- kgateway.dev/docs/envoy/latest/setup/customize/options/ (built-in fields and overlays)
- kgateway.dev/docs/envoy/latest/reference/api/ (`ProxyDeployment`, `GatewayParametersOverlays`)
- kgateway.dev/docs/envoy/latest/install/advanced (leader election)
- kgateway.dev/docs/envoy/latest/reference/helm/kgateway/ (controller Helm values)
- kgateway.dev/docs/envoy/latest/security/jwt/simple/basic/ (JWKS cache, token cache)
