# ext_authz on the sidecar namespace

Task 9, sidecar half. The mesh keeps its `CUSTOM` ext_authz layer unchanged. A small Go service stands in for the real authorizer. Ambient (waypoint `targetRefs`) is not built yet.

![ext_authz tested flow](diagrams/ext-authz-sidecar-tested.png)

## What decides allow or deny

The decision is the service's own logic. Istio does not define it. Envoy sends the check request, and the service answers with a status code: **200 = allow, anything else = deny** (the service returns 403). The whole rule in the Go service (`manifests/common/extauthz/main.go`):

```go
if strings.EqualFold(r.Header.Get("x-ext-authz"), "deny") {
    decision, status = "deny", http.StatusForbidden   // 403 to the caller
}                                                      // otherwise 200, allow
```

So a request is denied only when it carries `x-ext-authz: deny`. Everything else is allowed. The header is a stand-in for real logic (token claims, an entitlement lookup). The pattern comes from the sample authorizer in the Istio [External Authorization task](https://istio.io/latest/docs/tasks/security/authorization/authz-custom/), which allows on `x-ext-authz: allow`.

The service logs one line per check: decision, method, host, path, whether `Authorization` is present, and the unverified `iss` claim. It never logs the token.

## What Istio needs for the check to run

| Piece | Where | Purpose |
|---|---|---|
| `meshConfig.extensionProviders` entry `lab-ext-authz-http` of type `envoyExtAuthzHttp` (`service`, `port`, `includeRequestHeadersInCheck: ["authorization", "x-ext-authz"]`) | istiod Helm values | Registers the authorizer. Only headers listed here reach it. |
| `AuthorizationPolicy` with `action: CUSTOM`, `provider.name: lab-ext-authz-http`, `selector.matchLabels: ext-authz: enabled`, `rules: [{}]` | `demo-sidecar` | Turns the check on for labeled pods. |
| Label `ext-authz: enabled` on the `invoices-api` pod template | `demo-sidecar` | Selects the workload. `httpbin` has no label. |

Notes:

- `CUSTOM` without `rules` is rejected by the Istio webhook ("meaningless as it will never be triggered"). The empty rule `{}` matches every request.
- The service runs in `demo-sidecar`, next to the apps, with its own sidecar. Calls to it use mTLS under the namespace STRICT policy.
- `forwardToken: true` on the gateway keeps `Authorization` in the request, so the sidecar can pass it in the check.

## Results

Run through the gateway with `make test-extauthz` (8 checks, all passed):

| Case | Response | Authz service called |
|---|---|---|
| `invoices-api`, issuer-a token | 200 | yes |
| `invoices-api`, issuer-b token | 200 | yes |
| `invoices-api`, valid token + `x-ext-authz: deny` | 403 | yes |
| No token | 401 at the gateway | no |
| Garbage token | 401 at the gateway | no |
| `httpbin` (unlabeled) + `x-ext-authz: deny` | 200 | no |
| Authz log | `authorization=yes` with `iss` of both realms | |

Sources checked: istio.io External Authorization task (extension provider fields, `CUSTOM` policy) and the live webhook error for the missing `rules`.

## Not tested yet

- Ambient: policy attached to the waypoint with `targetRefs` (needs task 4).
- A real authorizer with claim-based decisions.
