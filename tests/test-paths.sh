#!/usr/bin/env bash
# "Wildcard" test: one PathPrefix rule on /v1/mobile/invoices, no rewrite (host api.example.com).
# Each request carries a unique rid query value. The invoices-api log shows whether the request
# reached the backend and which URI it received; if it is not in the log, kgateway answered.
set -uo pipefail
cd "$(dirname "$0")/.."
# the invoices route requires a JWT (task 5); send a valid idp1 token so only path matching is tested
tok=$(./scripts/get-token.sh a)
port="${GW_LOCAL_PORT:-18082}"
kubectl -n kgateway-system port-forward svc/http "$port:8080" >/dev/null 2>&1 &
pf=$!
trap 'kill $pf 2>/dev/null || true' EXIT
for _ in $(seq 1 30); do curl -s -o /dev/null "http://localhost:$port/" && break; sleep 0.5; done

fail=0; n=0
check() { # method path expected_code expected_reaches_backend(yes|no)
  local method="$1" path="$2" want="$3" want_reach="$4" sep rid code uri reach ok=ok
  n=$((n+1)); rid="t$$-$n"
  case "$path" in *\?*) sep='&';; *) sep='?';; esac
  code=$(curl -s -o /dev/null -w '%{http_code}' -X "$method" "http://localhost:$port$path${sep}rid=$rid" -H 'host: api.example.com' -H "Authorization: Bearer $tok")
  sleep 0.3
  uri=$(kubectl -n demo-sidecar logs deploy/invoices-api -c invoices-api --since=30s 2>/dev/null \
        | grep "rid=$rid" | tail -1 | sed -n 's/.* uri="\{0,1\}\([^" ]*\)"\{0,1\} route=.*/\1/p')
  if [ -n "$uri" ]; then reach=yes; else reach=no; fi
  [ "$code" = "$want" ] || ok=FAIL
  [ "$reach" = "$want_reach" ] || ok=FAIL
  # the backend must get the path exactly as sent (no rewrite)
  [ "$reach" = no ] || [ "${uri%%rid=*}" = "$path$sep" ] || ok=FAIL
  [ "$ok" = ok ] || fail=1
  printf '%-4s %-6s %-46s -> %s  reached_backend=%-3s received=%s\n' "$ok" "$method" "$path" "$code" "$reach" "${uri:--}"
}

#     method path                                              code reaches
check GET    /v1/mobile/invoices                                307  yes   # go-httpbin redirects to the trailing slash
check GET    /v1/mobile/invoices/                               200  yes
check GET    /v1/mobile/invoices/get                            200  yes
check GET    /v1/mobile/invoices/anything/123                   200  yes
check GET    /v1/mobile/invoices/anything/a/b/c/d/e/f           200  yes
check GET    '/v1/mobile/invoices/anything/123/items?page=2'    200  yes
check POST   /v1/mobile/invoices/anything/123/pay               200  yes
check DELETE /v1/mobile/invoices/anything/123                   200  yes
check GET    /v1/mobile/invoices/does-not-exist                 404  yes
check GET    /v1/mobile/invoicesXYZ                             404  no
check GET    /v1/mobile/other                                   404  no
check GET    /v1/mobile                                         404  no
check GET    /V1/mobile/invoices/get                            404  no
exit $fail
