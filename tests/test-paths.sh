#!/usr/bin/env bash
# Path routing under /v1/mobile/invoices through kgateway (host api.example.com).
# For each request: status, which backend answered (from X-Forwarded-Client-Cert By=...sa/<name>),
# and the path the backend received.
set -uo pipefail
port="${GW_LOCAL_PORT:-18082}"
kubectl -n kgateway-system port-forward svc/http "$port:8080" >/dev/null 2>&1 &
pf=$!
out=$(mktemp)
trap 'kill $pf 2>/dev/null || true; rm -f "$out"' EXIT
for _ in $(seq 1 30); do curl -s -o /dev/null "http://localhost:$port/" && break; sleep 0.5; done

fail=0
check() { # path expected_code expected_backend(or -) expected_upstream_path(or -)
  local path="$1" want="$2" want_be="$3" want_up="$4"
  local code be up
  code=$(curl -s -o "$out" -w '%{http_code}' "http://localhost:$port$path" -H 'host: api.example.com')
  be=$(jq -r '.headers["X-Forwarded-Client-Cert"][0] // ""' "$out" 2>/dev/null | sed -n 's#.*By=spiffe://[^;]*/sa/\([^;]*\).*#\1#p')
  if [ "$be" = invoices-api ]; then
    # go-httpbin -prefix leaves its own prefix out of the echoed url, so read the received URI from its log
    sleep 0.3
    up=$(kubectl -n demo-sidecar logs deploy/invoices-api -c invoices-api --tail=1 | sed -n 's/.* uri="\{0,1\}\([^" ]*\)"\{0,1\} route=.*/\1/p')
  else
    up=$(jq -r '.url // ""' "$out" 2>/dev/null | sed -E 's#^https?://[^/]+##')
  fi
  local ok=ok
  [ "$code" = "$want" ] || ok=FAIL
  [ "$want_be" = - ] || [ "$be" = "$want_be" ] || ok=FAIL
  [ "$want_up" = - ] || [ "$up" = "$want_up" ] || ok=FAIL
  [ "$ok" = ok ] || fail=1
  printf '%-4s %-48s -> %s  backend=%-13s upstream_path=%s\n' "$ok" "$path" "$code" "${be:--}" "${up:--}"
}

check /v1/mobile/invoices/get                         200 invoices-api /v1/mobile/invoices/get
check '/v1/mobile/invoices/anything/123/items?page=2' 200 invoices-api '/v1/mobile/invoices/anything/123/items?page=2'
check /v1/mobile/invoices/status/201                  201 -            -
check /v1/mobile/invoices/reports/2026/q4             200 httpbin      /anything/reports/2026/q4
check /v1/mobile/invoicesXYZ                          404 -            -
check /v1/mobile/other                                404 -            -
check /V1/mobile/invoices/get                         404 -            -
exit $fail
