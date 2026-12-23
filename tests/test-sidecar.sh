#!/usr/bin/env bash
# Request through kgateway to httpbin in demo-sidecar. Prints status and the caller identity
# that the httpbin sidecar sees (X-Forwarded-Client-Cert, set by the sidecar on mTLS requests).
set -euo pipefail
port="${GW_LOCAL_PORT:-18081}"
kubectl -n kgateway-system port-forward svc/http "$port:8080" >/dev/null 2>&1 &
pf=$!
trap 'kill $pf 2>/dev/null || true' EXIT
for _ in $(seq 1 30); do curl -s -o /dev/null "http://localhost:$port/" && break; sleep 0.5; done

out=$(mktemp); trap 'kill $pf 2>/dev/null || true; rm -f "$out"' EXIT
# Retry briefly: right after the ambient label is applied, ztunnel can take a few seconds to pick up the gateway pod.
for _ in $(seq 1 10); do
  code=$(curl -s -o "$out" -w '%{http_code}' "http://localhost:$port/headers" -H 'host: sidecar.example.com')
  [ "$code" = 200 ] && break; sleep 2
done
echo "status: $code"
[ "$code" = 200 ] || exit 1
xfcc=$(jq -r '.headers["X-Forwarded-Client-Cert"][0] // ""' "$out")
echo "XFCC: ${xfcc:-<none>}"
expected="URI=spiffe://cluster.local/ns/kgateway-system/sa/http"
if [[ "$xfcc" == *"$expected"* ]]; then echo "ok: mTLS from the kgateway proxy identity"; else echo "FAIL: caller is not $expected"; exit 1; fi
