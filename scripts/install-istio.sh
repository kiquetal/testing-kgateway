#!/usr/bin/env bash
# Install Istio with Helm: ambient profile (istiod, CNI, ztunnel).
# istiod with profile=ambient still supports sidecar injection per namespace.
set -euo pipefail
cd "$(dirname "$0")/.."
source versions.env

helm repo add istio https://istio-release.storage.googleapis.com/charts >/dev/null 2>&1 || true
helm repo update istio >/dev/null

helm upgrade -i istio-base istio/base -n istio-system --create-namespace \
  --version "$ISTIO_VERSION" --wait
helm upgrade -i istiod istio/istiod -n istio-system \
  --version "$ISTIO_VERSION" --set profile=ambient --wait
helm upgrade -i istio-cni istio/cni -n istio-system \
  --version "$ISTIO_VERSION" --set profile=ambient --wait
helm upgrade -i ztunnel istio/ztunnel -n istio-system \
  --version "$ISTIO_VERSION" --wait
