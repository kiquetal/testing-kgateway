SHELL := /bin/bash
include versions.env
export

.PHONY: help check-tools

help:
	@echo "Targets: check-tools (more are added per task)"

check-tools:
	@for t in minikube kubectl helm gh docker openssl jq curl; do \
	  if command -v $$t >/dev/null 2>&1; then echo "ok      $$t"; else echo "MISSING $$t"; fail=1; fi; \
	done; test -z "$$fail"
