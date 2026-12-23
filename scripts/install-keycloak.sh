#!/usr/bin/env bash
# Install Keycloak (lab JWT issuer) with realms issuer-a and issuer-b.
# Secrets are generated once into .tmp/keycloak.env (gitignored) and stored in a Kubernetes Secret.
set -euo pipefail
cd "$(dirname "$0")/.."
source versions.env

ENV_FILE=.tmp/keycloak.env
mkdir -p .tmp
if [ ! -f "$ENV_FILE" ]; then
  umask 077
  {
    echo "KC_BOOTSTRAP_ADMIN_USERNAME=admin"
    echo "KC_BOOTSTRAP_ADMIN_PASSWORD=$(openssl rand -hex 16)"
    echo "KC_CLIENT_A_SECRET=$(openssl rand -hex 24)"
    echo "KC_CLIENT_B_SECRET=$(openssl rand -hex 24)"
  } > "$ENV_FILE"
  echo "generated $ENV_FILE"
fi

kubectl apply -f manifests/keycloak/namespace.yaml
kubectl -n keycloak create secret generic keycloak-secrets --from-env-file="$ENV_FILE" \
  --dry-run=client -o yaml | kubectl apply -f -
kubectl -n keycloak create configmap keycloak-realms --from-file=manifests/keycloak/realms/ \
  --dry-run=client -o yaml | kubectl apply -f -
sed "s/KEYCLOAK_VERSION/${KEYCLOAK_VERSION}/" manifests/keycloak/keycloak.yaml | kubectl apply -f -
kubectl -n keycloak rollout status deploy/keycloak --timeout=300s
