# Path routing: everything under `/v1/mobile/invoices`

One `PathPrefix` rule works as a wildcard for every path under one base path. There is no rewrite, so the backend receives the path exactly as the client sent it. Tested on minikube `kgw`, 2026-12-23 (`make test-paths`).

## Route

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: invoices
  namespace: demo-sidecar
spec:
  parentRefs:
    - name: http
      namespace: kgateway-system
  hostnames:
    - api.example.com
  rules:
    - matches:
        - path:
            type: PathPrefix
            value: /v1/mobile/invoices
      backendRefs:
        - name: invoices-api
          port: 8000
```

Gateway API has no `*` syntax. `PathPrefix` is the wildcard. Write `/v1/mobile/invoices`, not `/v1/mobile/invoices/*`.

```
api.example.com --> kgateway proxy
   |
   |-- /v1/mobile/invoices          -+
   |-- /v1/mobile/invoices/         |  PathPrefix /v1/mobile/invoices
   |-- /v1/mobile/invoices/a/b/c... |  path unchanged
   |-- any method, any query       -+--> invoices-api (demo-sidecar)
   |
   '-- /v1/mobile/invoicesXYZ, /v1/mobile/other, /v1/mobile, /V1/... --> 404 from kgateway
```

`invoices-api` is go-httpbin started with `-prefix /v1/mobile/invoices`. It serves its whole API under that base path, like a real service would. Files: `manifests/sidecar/invoices-api.yaml`, `manifests/sidecar/httproute-invoices.yaml`, `tests/test-paths.sh`.

## Results

Each request carries a unique `rid` query value. "Reached backend" means the request shows up in the invoices-api log, and "received" is the URI from that log.

| Method | Request path | Status | Reached backend | Backend received |
|---|---|---|---|---|
| GET | `/v1/mobile/invoices` | 307 | yes | `/v1/mobile/invoices` (go-httpbin redirects to the trailing slash) |
| GET | `/v1/mobile/invoices/` | 200 | yes | `/v1/mobile/invoices/` |
| GET | `/v1/mobile/invoices/get` | 200 | yes | `/v1/mobile/invoices/get` |
| GET | `/v1/mobile/invoices/anything/123` | 200 | yes | `/v1/mobile/invoices/anything/123` |
| GET | `/v1/mobile/invoices/anything/a/b/c/d/e/f` | 200 | yes | same, 8 segments deep |
| GET | `/v1/mobile/invoices/anything/123/items?page=2` | 200 | yes | same, query kept |
| POST | `/v1/mobile/invoices/anything/123/pay` | 200 | yes | same |
| DELETE | `/v1/mobile/invoices/anything/123` | 200 | yes | same |
| GET | `/v1/mobile/invoices/does-not-exist` | 404 | **yes** | the backend has no such path, so this is the app's own 404 |
| GET | `/v1/mobile/invoicesXYZ` | 404 | no | kgateway 404, not a whole segment |
| GET | `/v1/mobile/other` | 404 | no | kgateway 404 |
| GET | `/v1/mobile` | 404 | no | kgateway 404, shorter than the prefix |
| GET | `/V1/mobile/invoices/get` | 404 | no | kgateway 404, matching is case-sensitive |

So a 404 can come from two places. If the path is under the prefix, the backend answers. If it is outside the prefix, kgateway answers and the backend never sees the request.

## Trailing slash (rechecked with JWT on, 2026-12-24)

| Request path | With JWT | Without JWT | Who answered |
|---|---|---|---|
| `/v1/mobile/invoices` | 307, `location: /` | 401 | backend (go-httpbin redirects; its `location: /` drops the prefix, an app quirk) |
| `/v1/mobile/invoices/` | 200 | 401 | backend |
| `/v1/mobile/invoices/get` | 200 | 401 | backend |
| `/v1/mobile/invoices/get/` | 404 | 401 | backend (app has no `/get/`, see its log) |

All four forms match the route, and kgateway forwards the path exactly as sent, slash or not. JWT applies to every form, so a trailing slash does not skip the check. How the app treats the slash is up to the app.

## Matching rules (Gateway API spec)

| Topic | Rule |
|---|---|
| `PathPrefix` | matches whole path segments and is case-sensitive. `/abc` matches `/abc`, `/abc/` and `/abc/def`, but not `/abcd` |
| Methods and query | not part of the match unless you add `method` or `queryParams` |
| Path to the backend | unchanged unless a `URLRewrite` filter is set (none here) |
| No rule matches | 404 from the gateway |

## Compared with KrakenD

KrakenD lists each endpoint (`url_pattern`). Here, one `PathPrefix` rule covers the whole API, and the backend keeps its own routing. If only some paths should be public, as with a KrakenD endpoint list, use `Exact` or narrower `PathPrefix` rules and no catch-all.

Sources: gateway-api.sigs.k8s.io/reference/api-spec (PathMatchType, HTTPRouteRule), `kubectl explain httproute.spec.rules.matches`.
