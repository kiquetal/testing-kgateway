#!/usr/bin/env bash
# Install the Kubernetes Gateway API standard CRDs.
set -euo pipefail
cd "$(dirname "$0")/.."
source versions.env

kubectl apply -f "https://github.com/kubernetes-sigs/gateway-api/releases/download/${GATEWAY_API_VERSION}/standard-install.yaml"
kubectl wait --for=condition=Established crd/gateways.gateway.networking.k8s.io --timeout=60s
