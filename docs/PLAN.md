# Implementation Plan: testing-kgateway

## Problem
Show kgateway as the API gateway layer (Kubernetes Gateway API) in front of an Istio mesh, in sidecar and ambient modes, with diagrams, validated on minikube. Tests cover multiple JWT issuers, per-route JWT and a custom 401.

## Requirements
- Public GitHub repo `testing-kgateway`, one or more commits per task, pushed to `main`.
- Latest stable kgateway, Istio and Gateway API, pinned in `versions.env`. CRD field names verified against official docs/`kubectl explain`.
- kgateway is a standalone edge gateway (own Envoy). Istio handles east-west: sidecar in `demo-sidecar`, ambient (ztunnel + waypoint) in `demo-ambient`. Same backend in both.
- Gateway-level JWT with two issuers (in-cluster jwks-server, generated keys), per-route provider selection, custom 401 body/content-type/headers. Istio RequestAuthentication/AuthorizationPolicy as second layer.
- Contents: README, docs/ (mermaid), manifests/{common,sidecar,ambient}, scripts/, tests/ (curl), Makefile. No CI.

## Background
- JWT: `GatewayExtension` (spec.jwt.providers: issuer + JWKS) referenced by a `TrafficPolicy` (attachable to Gateway, HTTPRoute or rule).
- Custom 401: the JWT 401 is an Envoy local reply, so it is customized with a `ListenerPolicy` `localReplies` (defaultBodyFormat / mappers), per kgateway "Local replies" docs.
- Istio integration docs exist for sidecar and ambient ingress.

## Architecture
Client + JWT -> kgateway Envoy (Gateway/HTTPRoute, GatewayExtension + TrafficPolicy) -> (a) mTLS via sidecar to `demo-sidecar` app, or (b) ztunnel -> waypoint -> `demo-ambient` app. jwks-server serves issuers A and B.

Layout: README.md, versions.env, Makefile, docs/{PLAN,architecture,sidecar,ambient,jwt,testing}.md, manifests/{common,sidecar,ambient}, scripts/{setup-minikube,gen-jwt,deploy,teardown}.sh, tests/{test-jwt,test-401,run-all}.sh

## Tasks
1. **Bootstrap**: rename folder, git init, GitHub repo, README, .gitignore, versions.env, PLAN.md, `make check-tools`.
2. **Cluster**: minikube, Gateway API CRDs, Istio (ambient profile, per-namespace sidecar injection), kgateway via Helm. `make up`, `make verify-install`.
3. **Sidecar path**: `demo-sidecar`, echo backend, Gateway, HTTPRoute. 200 without JWT, mTLS confirmed. docs/sidecar.md.
4. **Ambient path**: `demo-ambient`, same backend, waypoint, Gateway, HTTPRoute. No sidecar, ztunnel in path. docs/ambient.md with comparison table.
5. **JWT**: jwks-server (issuers A, B), gen-jwt.sh (valid, expired, bad signature). Routes `/api/a`, `/api/b`, `/api/any`, public `/health`. `make test-jwt` matrix on both namespaces.
6. **Custom 401**: JSON body, content-type, `x-auth-error` header. tests/test-401.sh.
7. **Istio second layer**: RequestAuthentication + AuthorizationPolicy on backend (sidecar) and waypoint (ambient). Direct-to-backend bypass rejected; claim-based rule enforced. docs/jwt.md.
8. **Docs and wrap-up**: README, architecture diagrams (flows, sidecar vs ambient, JWT/401 sequence), testing.md, troubleshooting. `make test-all` from clean `make up`.
