#!/usr/bin/env bash
# Print an access token from the lab Keycloak (client credentials grant).
#   scripts/get-token.sh a     -> token from realm issuer-a (client-a)
#   scripts/get-token.sh b     -> token from realm issuer-b (client-b)
# Uses a temporary port-forward to the Keycloak Service. The token "iss" is fixed by KC_HOSTNAME.
set -euo pipefail
cd "$(dirname "$0")/.."

r="${1:-a}"
case "$r" in a|b) ;; *) echo "usage: $0 a|b" >&2; exit 2;; esac
source .tmp/keycloak.env
secret_var="KC_CLIENT_${r^^}_SECRET"
port="${KC_LOCAL_PORT:-18080}"

kubectl -n keycloak port-forward svc/keycloak "$port:8080" >/dev/null 2>&1 &
pf=$!
trap 'kill $pf 2>/dev/null || true' EXIT
for _ in $(seq 1 30); do curl -s -o /dev/null "http://localhost:$port/" && break; sleep 0.5; done

curl -sf "http://localhost:$port/realms/issuer-$r/protocol/openid-connect/token" \
  -d grant_type=client_credentials \
  -d "client_id=client-$r" \
  --data-urlencode "client_secret=${!secret_var}" | jq -r .access_token
