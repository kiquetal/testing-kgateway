# Path routing: an API under `/v1/mobile/invoices`

How to expose an API that serves many paths below one base path, and how to send one sub-path somewhere else. Tested on minikube `kgw`, 2026-12-23 (`make test-paths`).

## Short answer

You do not list every path of the API. One `PathPrefix` rule on the base path covers all paths below it, and the request path goes to the backend unchanged. Add more rules only for sub-paths that need a different backend, a rewrite or a different policy.

```yaml
rules:
  - matches:
      - path: { type: PathPrefix, value: /v1/mobile/invoices }
    backendRefs:
      - { name: invoices-api, port: 8000 }
```

## What the lab deploys

```
client, host: api.example.com
   |
   v
kgateway proxy (Gateway http, kgateway-system)
   |
   |  HTTPRoute "invoices" (demo-sidecar)
   |
   |-- PathPrefix /v1/mobile/invoices/reports   (longest prefix, wins)
   |      URLRewrite ReplacePrefixMatch -> /anything/reports
   |      -> httpbin            receives /anything/reports/2026/q4
   |
   |-- PathPrefix /v1/mobile/invoices           (everything else below the base path)
   |      no rewrite, path passed through
   |      -> invoices-api       receives /v1/mobile/invoices/get, /anything/123/items?page=2, ...
   |
   '-- no match (/v1/mobile/invoicesXYZ, /v1/mobile/other, /V1/...) -> 404 from kgateway
```

- `invoices-api` is go-httpbin started with `-prefix /v1/mobile/invoices`, so it serves its whole API under that base path, like a real service would.
- In the manifest, the general rule is listed **before** the specific one. The specific one still wins, so the longest prefix decides, not the order of the rules.

Files: `manifests/sidecar/invoices-api.yaml`, `manifests/sidecar/httproute-invoices.yaml`, `tests/test-paths.sh`.

## Results

| Request path | Status | Backend | Path the backend received |
|---|---|---|---|
| `/v1/mobile/invoices/get` | 200 | invoices-api | `/v1/mobile/invoices/get` |
| `/v1/mobile/invoices/anything/123/items?page=2` | 200 | invoices-api | `/v1/mobile/invoices/anything/123/items?page=2` |
| `/v1/mobile/invoices/status/201` | 201 | invoices-api | (status passed through from the backend) |
| `/v1/mobile/invoices/reports/2026/q4` | 200 | httpbin | `/anything/reports/2026/q4` |
| `/v1/mobile/invoicesXYZ` | 404 | none | |
| `/v1/mobile/other` | 404 | none | |
| `/V1/mobile/invoices/get` | 404 | none | |

The backend is identified from `X-Forwarded-Client-Cert` (`By=spiffe://.../sa/<name>`). For invoices-api, the received path comes from its own request log (`uri=`), because go-httpbin leaves its prefix out of the URL it echoes.

## Rules (Gateway API spec)

| Topic | Rule |
|---|---|
| `PathPrefix` | matches whole path segments and is case-sensitive. `/abc` matches `/abc`, `/abc/` and `/abc/def`, but not `/abcd` |
| `Exact` | only that path. `/abc` does not match `/abc/` |
| Several rules match | precedence: `Exact` path, then the longest `PathPrefix`, then method, then the most header matches, then the most query param matches. If still tied, the first rule in the list wins |
| No rule matches | 404 |
| Path to the backend | unchanged unless a `URLRewrite` filter is set |
| `ReplacePrefixMatch` | replaces only the matched prefix and keeps the rest. Only valid with a `PathPrefix` match |
| `ReplaceFullPath` | replaces the whole path |

## Common patterns

| Backend expects | Rule |
|---|---|
| the full public path (`/v1/mobile/invoices/...`) | `PathPrefix` only, no filter (this lab's `invoices-api`) |
| paths without the base (`/...`) | `PathPrefix` + `URLRewrite` `ReplacePrefixMatch: /` |
| a different base (`/api/invoices/...`) | `PathPrefix` + `ReplacePrefixMatch: /api/invoices` |
| one sub-path served by another service | an extra rule with the longer prefix and its own `backendRefs` |
| only some methods (for example `GET` on reports) | add `method: GET` to the match |

## Compared with KrakenD

KrakenD lists each endpoint (`url_pattern`) and maps it to a backend URL. With kgateway, one `PathPrefix` rule covers the whole API, and the backend keeps its own routing. If you want only some paths to be reachable, as with a KrakenD endpoint list, add `Exact` or narrower `PathPrefix` rules for those paths and no catch-all.

Sources: gateway-api.sigs.k8s.io/reference/api-spec (PathMatchType, HTTPRouteRule precedence), gateway-api.sigs.k8s.io/guides/user-guides/http-redirect-rewrite/, `kubectl explain httproute.spec.rules.filters.urlRewrite.path`.
