#!/usr/bin/env bash
# Deploy the kgateway Gateway and the demo-sidecar path (httpbin + HTTPRoute).
set -euo pipefail
cd "$(dirname "$0")/.."

# Put the gateway proxy in the ambient mesh so ztunnel carries its traffic to the sidecars over HBONE (mTLS).
kubectl label ns kgateway-system istio.io/dataplane-mode=ambient --overwrite
kubectl apply -f manifests/common/gateway.yaml
kubectl apply -f manifests/sidecar/namespace.yaml
kubectl apply -f manifests/sidecar/httpbin.yaml
kubectl apply -f manifests/sidecar/httproute.yaml
kubectl apply -f manifests/sidecar/peerauthentication.yaml
kubectl apply -f manifests/sidecar/invoices-api.yaml
kubectl apply -f manifests/sidecar/httproute-invoices.yaml

kubectl -n demo-sidecar rollout status deploy/httpbin --timeout=180s
kubectl -n demo-sidecar rollout status deploy/invoices-api --timeout=180s
kubectl -n kgateway-system wait gateway/http --for=condition=Programmed --timeout=180s
kubectl -n kgateway-system rollout status deploy/http --timeout=180s
