#!/usr/bin/env bash
# Install kgateway (CRDs + control plane) with Helm.
set -euo pipefail
cd "$(dirname "$0")/.."
source versions.env

CHARTS=oci://cr.kgateway.dev/kgateway-dev/charts
helm upgrade -i kgateway-crds "$CHARTS/kgateway-crds" -n kgateway-system \
  --create-namespace --version "$KGATEWAY_VERSION" --wait
helm upgrade -i kgateway "$CHARTS/kgateway" -n kgateway-system \
  --version "$KGATEWAY_VERSION" --wait
