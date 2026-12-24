#!/usr/bin/env bash
# JWT at the gateway: ReferenceGrant to Keycloak, providers (GatewayExtension), policy on the invoices route.
set -euo pipefail
cd "$(dirname "$0")/.."
kubectl apply -f manifests/keycloak/referencegrant.yaml
kubectl apply -f manifests/common/jwt-gatewayextension.yaml
kubectl apply -f manifests/sidecar/jwt-trafficpolicy.yaml
kubectl apply -f manifests/common/local-replies.yaml
