#!/usr/bin/env bash
# JWT at the gateway (task 5). The invoices route (api.example.com) requires a JWT from idp1 or idp2.
# The httpbin route (sidecar.example.com) has no JWT policy and must stay open.
set -uo pipefail
cd "$(dirname "$0")/.."
port="${GW_LOCAL_PORT:-18085}"

tok_a=$(./scripts/get-token.sh a); tok_b=$(./scripts/get-token.sh b)
[ -n "$tok_a" ] && [ -n "$tok_b" ] || { echo "could not get tokens from Keycloak"; exit 1; }
# tampered: change one character in the signature (last segment)
sig=${tok_a##*.}; first=${sig:0:1}; [ "$first" = A ] && repl=B || repl=A
tok_tampered="${tok_a%.*}.${repl}${sig:1}"
# unknown issuer: well-formed token with an issuer that is not configured (signature is not valid either)
b64() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }
now=$(date +%s)
tok_unknown="$(printf '{"alg":"RS256","typ":"JWT"}' | b64).$(printf '{"iss":"https://unknown.example.com/","aud":"kgw-lab","exp":%d}' $((now+300)) | b64).$(printf 'x' | b64)"

kubectl -n kgateway-system port-forward svc/http "$port:8080" >/dev/null 2>&1 &
pf=$!; out=$(mktemp)
trap 'kill $pf 2>/dev/null || true; rm -f "$out"' EXIT
for _ in $(seq 1 30); do curl -s -o /dev/null "http://localhost:$port/" && break; sleep 0.5; done

fail=0
check() { # description host path token(or -) expected_code
  local desc="$1" host="$2" path="$3" tok="$4" want="$5" code ok=ok
  if [ "$tok" = - ]; then
    code=$(curl -s -o "$out" -w '%{http_code}' "http://localhost:$port$path" -H "host: $host")
  else
    code=$(curl -s -o "$out" -w '%{http_code}' "http://localhost:$port$path" -H "host: $host" -H "Authorization: Bearer $tok")
  fi
  [ "$code" = "$want" ] || { ok=FAIL; fail=1; }
  printf '%-4s %-44s -> %s (want %s)  %s\n' "$ok" "$desc" "$code" "$want" "$(head -c 60 "$out" | tr -d '\n')"
}

P=/v1/mobile/invoices/get
check "invoices: token from idp1 (issuer-a)"  api.example.com     $P  "$tok_a"        200
check "invoices: token from idp2 (issuer-b)"  api.example.com     $P  "$tok_b"        200
check "invoices: no token"                    api.example.com     $P  -               401
check "invoices: garbage token"               api.example.com     $P  garbage         401
check "invoices: tampered signature"          api.example.com     $P  "$tok_tampered" 401
check "invoices: unknown issuer"              api.example.com     $P  "$tok_unknown"  401
check "httpbin (no policy): no token"         sidecar.example.com /headers -          200

# forwardToken: the backend must still receive Authorization (needed later by ext_authz)
curl -s -o "$out" "http://localhost:$port/v1/mobile/invoices/headers" -H 'host: api.example.com' -H "Authorization: Bearer $tok_a"
fwd=$(jq -r '.headers.Authorization[0] // ""' "$out")
if [ "$fwd" = "Bearer $tok_a" ]; then echo "ok   backend received the original Authorization header (forwardToken)"; else echo "FAIL backend did not receive Authorization"; fail=1; fi

# custom 401 (ListenerPolicy local-replies): JSON body, content-type, x-auth-error header
hdr=$(mktemp)
curl -s -D "$hdr" -o "$out" "http://localhost:$port/v1/mobile/invoices/get" -H 'host: api.example.com'
if grep -qi '^content-type: application/json' "$hdr" && grep -qi '^x-auth-error: jwt' "$hdr" \
   && [ "$(jq -r '.error + "|" + .message + "|" + (.status|tostring)' "$out")" = "unauthorized|Jwt is missing|401" ]; then
  echo "ok   gateway 401 has the custom JSON body: $(cat "$out")"
else echo "FAIL custom 401 body: $(cat "$out")"; fail=1; fi
# a 401 from the backend must stay as the backend sent it (mappers only change local replies)
curl -s -D "$hdr" -o "$out" "http://localhost:$port/status/401" -H 'host: sidecar.example.com'
if grep -q '^HTTP/1.1 401' "$hdr" && ! grep -qi '^x-auth-error' "$hdr" && grep -qi '^x-envoy-upstream-service-time' "$hdr"; then
  echo "ok   backend 401 (httpbin /status/401) is unchanged"
else echo "FAIL backend 401 was modified"; fail=1; fi
rm -f "$hdr"
exit $fail
