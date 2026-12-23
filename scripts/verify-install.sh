#!/usr/bin/env bash
# Check that Gateway API, Istio (ambient components) and kgateway are healthy.
set -euo pipefail
cd "$(dirname "$0")/.."

fail=0
check() { if "${@:2}" >/dev/null 2>&1; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }

check "Gateway API CRD"       kubectl get crd gateways.gateway.networking.k8s.io
check "kgateway CRD"          kubectl get crd trafficpolicies.gateway.kgateway.dev
check "istiod ready"          kubectl -n istio-system rollout status deploy/istiod --timeout=60s
check "istio-cni ready"       kubectl -n istio-system rollout status ds/istio-cni-node --timeout=60s
check "ztunnel ready"         kubectl -n istio-system rollout status ds/ztunnel --timeout=60s
check "kgateway ready"        kubectl -n kgateway-system rollout status deploy/kgateway --timeout=60s
check "GatewayClass kgateway" kubectl get gatewayclass kgateway
check "GatewayClass waypoint" kubectl get gatewayclass istio-waypoint
exit $fail
