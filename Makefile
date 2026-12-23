SHELL := /bin/bash
include versions.env
export

.PHONY: help check-tools cluster gateway-api istio kgateway keycloak deploy-sidecar test-sidecar test-paths up verify-install down

help:
	@echo "Targets: check-tools cluster gateway-api istio kgateway keycloak deploy-sidecar test-sidecar test-paths up verify-install down"

check-tools:
	@for t in minikube kubectl helm gh docker openssl jq curl; do \
	  if command -v $$t >/dev/null 2>&1; then echo "ok      $$t"; else echo "MISSING $$t"; fail=1; fi; \
	done; test -z "$$fail"

cluster:
	./scripts/setup-minikube.sh

gateway-api:
	./scripts/install-gateway-api.sh

istio:
	./scripts/install-istio.sh

kgateway:
	./scripts/install-kgateway.sh

keycloak:
	./scripts/install-keycloak.sh

deploy-sidecar:
	./scripts/deploy-sidecar.sh

test-sidecar:
	./tests/test-sidecar.sh

test-paths:
	./tests/test-paths.sh

up: cluster gateway-api istio kgateway verify-install

verify-install:
	./scripts/verify-install.sh

down:
	minikube delete -p $(MINIKUBE_PROFILE)
