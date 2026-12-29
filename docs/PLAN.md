# Implementation Plan: testing-kgateway

## Problem
Show kgateway as the API gateway layer (Kubernetes Gateway API) in front of an Istio mesh, in sidecar and ambient modes, with diagrams, validated on minikube. Tests cover multiple JWT issuers, per-route JWT and a custom 401.

## Requirements
- Public GitHub repo `testing-kgateway`, one or more commits per task, pushed to `main`.
- Latest stable kgateway, Istio and Gateway API, pinned in `versions.env`. CRD field names verified against official docs/`kubectl explain`.
- kgateway is a standalone edge gateway (own Envoy). Istio handles east-west: sidecar in `demo-sidecar`, ambient (ztunnel + waypoint) in `demo-ambient`. Same backend in both.
- Gateway-level JWT with two issuers (in-cluster Keycloak, realms `issuer-a` and `issuer-b`), per-route provider selection, custom 401 body/content-type/headers. Istio `RequestAuthentication` (JWT validation inside the mesh) is deferred to phase 2 (task 7). The `AuthorizationPolicy` with `action: CUSTOM` that enforces ext_authz on selected services is not a second layer. It is the current mechanism and is in phase 1 (task 9).
- Migration case: an existing API gateway at the edge is replaced by kgateway. The existing Istio ext_authz layer (HTTP provider, `AuthorizationPolicy` `CUSTOM` selected by label) is kept unchanged.
- Contents: public repo has README, docs/ and diagrams. Runnable files (manifests/{common,sidecar,ambient}, scripts/, tests/ (curl), Makefile, versions.env) live only in the private playbook repo. No CI.

## Background
- JWT: `GatewayExtension` (spec.jwt.providers: issuer + JWKS) referenced by a `TrafficPolicy` (attachable to Gateway, HTTPRoute or rule).
- Custom 401: the JWT 401 is an Envoy local reply, so it is customized with a `ListenerPolicy` `localReplies` (defaultBodyFormat / mappers), per kgateway "Local replies" docs.
- Istio integration docs exist for sidecar and ambient ingress.
- ext_authz: Istio `meshConfig.extensionProviders` entry of type `envoyExtAuthzHttp`, used by an `AuthorizationPolicy` with `action: CUSTOM`. Sidecar mode selects workloads with `selector.matchLabels`. Ambient mode needs the policy attached to the waypoint with `targetRefs`, because ztunnel is L4 only. Field names to be verified against istio.io docs before writing manifests.

## Architecture
Client + JWT -> kgateway Envoy (Gateway/HTTPRoute, GatewayExtension + TrafficPolicy) -> (a) mTLS via sidecar to `demo-sidecar` app, or (b) ztunnel -> waypoint -> `demo-ambient` app. Keycloak (namespace `keycloak`) serves issuers A and B as two realms; kgateway fetches JWKS from its in-cluster Service.

Layout: README.md, versions.env, Makefile, docs/{PLAN,architecture,sidecar,ambient,testing,path-routing,jwt-gateway}.md (docs/jwt.md in phase 2; migration and design notes are kept outside this repo), docs/diagrams/, manifests/{common,sidecar,ambient}, scripts/{setup-minikube,install-keycloak,get-token,deploy,teardown,export-drawio}.sh, manifests/keycloak/, tests/{test-jwt,test-401,test-extauthz,run-all}.sh

## Target flow (phase 1)
Client gets a JWT from IdP1 or IdP2 -> kgateway validates it against either provider (one `GatewayExtension`, two providers, a token valid for either one is accepted, `validationMode` Strict, `forwardToken: true`) -> `HTTPRoute` -> service sidecar runs the `CUSTOM` ext_authz check with the token -> app. IdP1 is Keycloak `issuer-a`. IdP2 is Keycloak `issuer-b` as a stand-in, replaced by an external SaaS IdP dev tenant when available (the kgateway docs have an Auth0 guide) (`Backend` + `BackendConfigPolicy` TLS, `iss` with trailing slash, `audiences`).

Tests: IdP1 token + allow = 200; IdP2 token + allow = 200; no, expired, tampered or unknown-issuer token = 401 at the gateway and the authz service is not called; valid token + authz deny = 403 from the sidecar; the authz service receives `Authorization` for tokens from both IdPs.

## Tasks

Status (2026-12-29): 1, 2, 3, 5, 6 done. 9 done for `demo-sidecar` (ambient half waits for 4). Open: 4, 7 (phase 2), 8, 10. Done outside the numbered tasks: external IdP over HTTPS, daily ext_authz audit, thin access log for every request, request ID kept from the caller and logged by ext_authz, app calling an external API, `x-api-id` set by the route, fixed 401 message without path. Next: path normalization tests, then task 4 (ambient), then task 10.

1. **Bootstrap**: rename folder, git init, GitHub repo, README, .gitignore, versions.env, PLAN.md, `make check-tools`.
2. **Cluster**: minikube, Gateway API CRDs, Istio (ambient profile, per-namespace sidecar injection), kgateway via Helm. `make up`, `make verify-install`.
3. **Sidecar path**: `demo-sidecar`, echo backend, Gateway, HTTPRoute. 200 without JWT, mTLS confirmed. docs/sidecar.md.
4. **Ambient path**: `demo-ambient`, same backend, waypoint, Gateway, HTTPRoute. No sidecar, ztunnel in path. docs/ambient.md with comparison table.
5. **JWT**: Keycloak (`make keycloak`, realms `issuer-a` and `issuer-b`, client-credentials clients, fixed hostname so `iss` is stable), get-token.sh (valid token per realm; expired and bad-signature cases from short lifespan / tampering). kgateway `jwks.remote` with `backendRef` to the Keycloak Service (cross-namespace, ReferenceGrant). Routes `/api/a`, `/api/b`, `/api/any`, public `/health`. Set `forwardToken: true` so the sidecar ext_authz check (task 9) still receives `Authorization`. This replaces JWT validation in the previous API gateway. Also test the gateway-wide pattern: one gateway-wide `TrafficPolicy` (`validationMode` Strict, no public routes) that returns 401 without a token on every route. `make test-jwt` matrix on both namespaces.
6. **Custom 401 and 401 logging**: `ListenerPolicy` `localReplies` mapper for 401 with a JSON body, content-type and `x-auth-error` header, matching the existing API's 401 response. `ListenerPolicy` `accessLog` (JSON, `statusCodeFilter`) so 401s from the gateway can be counted in the SIEM (fields: time, response_code, `%RESPONSE_CODE_DETAILS%`, client IP, path, request ID; never the token). Tell gateway 401s from backend 401s (details and empty upstream host, verify in lab). tests/test-401.sh checks body, headers and one log line per 401.
7. **Istio JWT validation in the mesh (phase 2, deferred; not in the first phase)**: `RequestAuthentication` plus claim-based `AuthorizationPolicy` rules on backend (sidecar) and waypoint (ambient). These are separate from the `CUSTOM` ext_authz policy of task 9. Direct-to-backend bypass rejected; claim-based rule enforced. docs/jwt.md.
8. **Docs and wrap-up**: README, architecture diagrams (flows, sidecar vs ambient, JWT/401 sequence), testing.md, troubleshooting. `make test-all` from clean `make up`.
9. **ext_authz (kept from the mesh)**: small HTTP authz service in `manifests/common`, registered as `envoyExtAuthzHttp` in `meshConfig.extensionProviders` (Helm values). `CUSTOM` AuthorizationPolicy selected by label on `demo-sidecar` (`selector`) and attached to the waypoint on `demo-ambient` (`targetRefs`). Labeled service is checked, unlabeled service is not. kgateway forwards the headers listed in `includeRequestHeadersInCheck`. tests/test-extauthz.sh (allow 200, deny 403, no-check) on both namespaces.
10. **Pod-to-pod by label (NetworkPolicy)**: Istio `AuthorizationPolicy` cannot select the caller by pod label, so pod-to-pod rules by label use Kubernetes `NetworkPolicy` (`podSelector`). First prove whether the lab CNI enforces NetworkPolicy (temporary deny-all on one pod). If it does not, recreate the cluster with a CNI that does (`--cni=calico`, only after asking). Deploy `pod-a`, `pod-b`, `pod-c` with their own service accounts. Matrix: allowed caller 200, other caller blocked, gateway still 200 with port 15008 allowed (ambient HBONE) and blocked without it. All other suites still pass. tests/test-netpol.sh.
