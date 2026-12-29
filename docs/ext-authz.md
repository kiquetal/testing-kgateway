# ext_authz on the sidecar namespace

Task 9, sidecar half. The mesh keeps its `CUSTOM` ext_authz layer unchanged. A small Go service stands in for the real authorizer. Ambient (waypoint `targetRefs`) is not built yet.

![ext_authz tested flow](diagrams/ext-authz-sidecar-tested.png)

## The allow/deny protocol (Istio `envoyExtAuthzHttp`)

Flow: client -> kgateway (JWT validated, token forwarded) -> `invoices-api` sidecar -> **check request** to the ext-authz service -> answer -> sidecar lets the request through or rejects it.

The protocol is the HTTP status code of the service's answer to the check request:

| Service answers | Sidecar does | Source |
|---|---|---|
| **HTTP 200** | **Allow.** Forwards the request to the app. Headers listed in `headersToUpstreamOnAllow` are copied into it. | istio.io MeshConfig `EnvoyExternalAuthorizationHttpProvider`: "allowed (HTTP code 200)" |
| **Any other code** (the lab uses 403) | **Deny.** Returns that status and body to the client. Headers listed in `headersToDownstreamOnDeny` are included (all of them if the list is empty). | same page: "not allowed (HTTP code other than 200)" |
| Unreachable, or network error | Deny with `statusOnError` (default 403), unless `failOpen: true` | same page, `statusOnError` and `failOpen` |

The check request is the original method and path (with `pathPrefix` prepended if set) plus the client headers named in `includeRequestHeadersInCheck`. It has no body. Source: [istio.io MeshConfig reference](https://istio.io/latest/docs/reference/config/istio.mesh.v1alpha1/#MeshConfig-ExtensionProvider-EnvoyExternalAuthorizationHttpProvider) and the [External Authorization task](https://istio.io/latest/docs/tasks/security/authorization/authz-custom/).

## The lab's decision logic (in the Go service)

Istio only enforces the code. The service decides from claims of the JWT that kgateway already validated (signature, `iss`, `exp`), which the caller cannot choose. The gateway does not check the audience, so the service does, per API. `manifests/common/extauthz/main.go`:

```go
var apis = []api{{
    name:      "invoices",
    base:      "/v1/mobile/invoices",
    audiences: []string{"kgw-lab"},                 // aud this API accepts
    clients: map[string][]string{                   // azp -> allowed base paths
        "client-a": {"/v1/mobile/invoices"},        // issuer-a: whole API
        "client-b": {"/v1/mobile/invoices/get"},    // issuer-b: read endpoint only
    },
}}
```

Checks, in order, deny by default: usable token, then the path belongs to a known API, then `aud` (a string or a list) contains one of the API's audiences, then the `azp` is listed, then the path is allowed for that client. Any failure gives 403 with the reason. A base path allows itself and the paths below it (`/v1/mobile/invoices` allows `/v1/mobile/invoices/get`, not `/v1/mobile/invoicesXYZ`). Unit tests cover these cases.

Only `authorization`, `x-request-id` and `x-api-id` (set by the route) are in `includeRequestHeadersInCheck`, so other client headers such as `x-ext-authz` never reach the service and cannot change the decision. `x-request-id` is only logged, never used in the decision.

The service does not verify the JWT signature, because the gateway already did. A real authorizer that callers inside the mesh can reach without going through the gateway must verify it, or rely on `RequestAuthentication` (phase 2, task 7).

The service logs one line per check: decision, reason, request ID, API, method, path, whether `Authorization` is present, `azp`, `aud` and `iss`. It never logs the token. Because the request ID is the same one the gateway logs, a 403 in the gateway's access line links to the exact deny reason here (tested 2026-12-29). The ID can be chosen by the caller, so the service logs it quoted and capped at 128 characters.

## The route tells the authorizer which API it is (`x-api-id`, tested 2026-12-29)

```
client (may send x-api-id) ─► kgateway
                                1. listener: remove x-api-id            (platform, before routing)
                                2. HTTPRoute filter: set x-api-id: <api> (developer, on the route)
                              ─► sidecar ─check: authorization, x-request-id, x-api-id─► authorizer
                                                       api by x-api-id (else by path), path must be under its base
```

| Request | App receives `x-api-id` | Authorizer |
|---|---|---|
| protected route, no client header | the route's value | picks the API from the header |
| client sends another API's id | the route's value (`set` overwrites) | picks the API from the header |
| route without the filter, client sends an id | none (removed at the gateway) | |

A header for one API cannot open another API's path, because the path must still be under that API's base. A label on the HTTPRoute cannot do this job: labels are not visible at request time. The header filter (standard Gateway API `RequestHeaderModifier`) carries the value.

Rollout note: in the first minutes after adding the header to `includeRequestHeadersInCheck`, a few checks arrived without it, then all did (likely connections on the old config while it drained, verify in lab). The path fallback kept those requests safe.

## What Istio needs for the check to run

| Piece | Where | Purpose |
|---|---|---|
| `meshConfig.extensionProviders` entry `lab-ext-authz-http` of type `envoyExtAuthzHttp` (`service`, `port`, `includeRequestHeadersInCheck: ["authorization", "x-request-id", "x-api-id"]`) | istiod Helm values | Registers the authorizer. Only headers listed here reach it. |
| `AuthorizationPolicy` with `action: CUSTOM`, `provider.name: lab-ext-authz-http`, `selector.matchLabels: ext-authz: enabled`, `rules: [{}]` | `demo-sidecar` | Turns the check on for labeled pods. |
| Label `ext-authz: enabled` on the `invoices-api` pod template | `demo-sidecar` | Selects the workload. `httpbin` has no label. |

Notes:

- `CUSTOM` without `rules` is rejected by the Istio webhook ("meaningless as it will never be triggered"). The empty rule `{}` matches every request.
- The service runs in `demo-sidecar`, next to the apps, with its own sidecar. Calls to it use mTLS under the namespace STRICT policy.
- `forwardToken: true` on the gateway keeps `Authorization` in the request, so the sidecar can pass it in the check.

## Turning the check on or off per workload

The policy selects pods by label, so whoever owns the app's Deployment decides whether it is checked: with `ext-authz: enabled` on the pod template it is checked, and without it the API is public for ext_authz. Tested on `httpbin`:

| Step | Result |
|---|---|
| no label | 200, authorizer not called |
| `kubectl label deploy httpbin ext-authz=enabled` | still 200. That labels the Deployment object, and the policy matches pods. |
| label on `spec.template.metadata.labels` | pods recreated, 403 `no usable token` (that route has no JWT) |
| `kubectl apply` of the file without the label | the label stays, because it was not in the last-applied config |
| JSON patch `op: remove` | back to 200 |

The check is per workload, not per route. If one workload serves public and protected paths, use `rules[].to.operation.paths` or `notPaths` in the policy, or split it.

## How the image gets into the cluster

There is no registry in the lab. The image is built straight into the minikube node's container runtime, and the Deployment is told never to pull it.

1. Build inside minikube (this is what `make deploy-extauthz` runs):

   ```sh
   minikube -p kgw image build -t ext-authz:dev manifests/common/extauthz
   ```

   The Dockerfile is a two-stage build: `golang:1.22` compiles a static binary (`CGO_ENABLED=0`), then the binary is copied into `gcr.io/distroless/static-debian12:nonroot`.

2. The Deployment uses the local tag and does not pull it:

   ```yaml
   image: ext-authz:dev
   imagePullPolicy: Never
   ```

   With `Never`, the kubelet uses only the image already on the node. If it is missing, the pod fails with `ErrImageNeverPull`.

3. Check that the image is there:

   ```sh
   minikube -p kgw image ls | grep ext-authz      # docker.io/library/ext-authz:dev
   ```

4. After changing `main.go`, rebuild with the same tag and restart, because the tag does not change:

   ```sh
   minikube -p kgw image build -t ext-authz:dev manifests/common/extauthz
   kubectl -n demo-sidecar rollout restart deploy/ext-authz
   ```

Alternative: build with the host Docker (`docker build -t ext-authz:dev manifests/common/extauthz`), then copy it in with `minikube -p kgw image load ext-authz:dev`.

On a real cluster, push to a registry the nodes can pull from (for example `registry.example.com/ext-authz:1.0.0`). Use a versioned tag or a digest, drop `imagePullPolicy: Never`, and add an `imagePullSecret` if the registry is private.

## Results

Run through the gateway with `make test-extauthz` (13 checks, all passed):

| Case | Response | Authz service called |
|---|---|---|
| issuer-a token, `/v1/mobile/invoices/get` | 200 | yes |
| issuer-a token, `/v1/mobile/invoices/headers` | 200 | yes |
| issuer-b token, `/v1/mobile/invoices/get` | 200 | yes |
| issuer-b token, `/v1/mobile/invoices/headers` | 403 `denied by ext-authz: path not allowed for client` | yes |
| issuer-b token + client header `x-ext-authz: allow` | 403 (header ignored) | yes |
| `client-c` token (issuer-a, `aud: other-app`) | passes the gateway, 403 `audience not accepted for api` | yes |
| No token / garbage token | 401 at the gateway | no |
| `httpbin` (unlabeled) | 200 | no |
| Authz log | `authorization=yes`, `azp`, `aud` and `iss` of both realms | |

### Design risk: protected route, unlabeled workload

With no audience check at the gateway, the pod label is the only audience check. The test creates a temporary protected route (no public label) to `httpbin`, which has no ext_authz label:

| Token | Result |
|---|---|
| none | 401 at the gateway (still not anonymous) |
| `client-c` (audience for another app) | **200**: a token issued for another app gets in |

So every protected API needs the ext_authz pod label.

### Daily audit

A read-only CronJob follows every `HTTPRoute` to its Service, the Deployments behind it, and the `CUSTOM` policies that select their pods. It prints one line per route and fails the Job when a protected route reaches a workload without ext_authz.

```
+-------------------------+---------------------+-------------------------------+--------+-------------------+-------------------+---------+
| HTTPRoute               | Host                | Path                          | Edge   | Service           | Workload ext_authz| Status  |
+-------------------------+---------------------+-------------------------------+--------+-------------------+-------------------+---------+
| demo-sidecar/invoices   | api.example.com     | PathPrefix /v1/mobile/invoices| jwt    | invoices-api:8000 | invoices-api: yes | ok      |
| demo-sidecar/httpbin    | sidecar.example.com | PathPrefix /                  | public | httpbin:8000      | httpbin: no       | public  |
| demo-sidecar/audit-risk | risk.example.com    | PathPrefix /v1/mobile/payments| jwt    | httpbin:8000      | httpbin: no       | NO  (!) |
+-------------------------+---------------------+-------------------------------+--------+-------------------+-------------------+---------+
```

`Edge` comes from the route label (`public`, or `jwt` by default). `Workload ext_authz` is `yes` when a `CUSTOM` policy selects the pod template. `NO` means JWT at the edge without an audience check in the mesh. Tested: the script and the in-cluster Job pass on the lab, fail on the temporary `audit-risk` route, and pass again after it is removed. It uses four list calls (routes, services, deployments, policies) and joins them in memory, with read-only RBAC.

## Not tested yet

- Ambient: policy attached to the waypoint with `targetRefs` (needs task 4).
- A real authorizer (signature verification, entitlement lookup).
