#!/usr/bin/env bash
# Start (or reuse) the minikube profile used by this lab.
set -euo pipefail
cd "$(dirname "$0")/.."
source versions.env

if minikube status -p "$MINIKUBE_PROFILE" >/dev/null 2>&1; then
  echo "minikube profile '$MINIKUBE_PROFILE' already running"
else
  minikube start -p "$MINIKUBE_PROFILE" --driver=docker \
    --cpus="$MINIKUBE_CPUS" --memory="$MINIKUBE_MEMORY"
fi
kubectl config use-context "$MINIKUBE_PROFILE"
kubectl wait --for=condition=Ready node --all --timeout=120s
