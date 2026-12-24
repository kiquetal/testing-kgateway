# JWT providers on an external IdP: HTTPS and certificates

Design from the kgateway OSS docs and the installed CRDs. **Not tested in the lab**, which uses an in-cluster Keycloak over HTTP.

![External IdP TLS](diagrams/jwt-external-idp-tls.png)

Source: [diagrams/jwt-external-idp-tls.drawio](diagrams/jwt-external-idp-tls.drawio).

## In-cluster vs external IdP

| IdP | `jwks.remote.backendRef` | TLS |
|---|---|---|
| In-cluster Keycloak (this lab) | `Service` (`keycloak/keycloak:8080`), plus a `ReferenceGrant` | none, plain HTTP |
| External IdP (SaaS or corporate) | `Backend` (`type: Static`, host and port 443) | `BackendConfigPolicy` on that `Backend` |

## Resources for an external IdP

```yaml
apiVersion: gateway.kgateway.dev/v1alpha1
kind: Backend
metadata: { name: idp, namespace: kgateway-system }
spec:
  type: Static
  static:
    hosts:
      - host: idp.example.com
        port: 443
---
apiVersion: gateway.kgateway.dev/v1alpha1
kind: GatewayExtension
metadata: { name: jwt, namespace: kgateway-system }
spec:
  jwt:
    providers:
      - name: external
        issuer: https://idp.example.com/          # copy iss from a real token (Auth0 ends with /)
        audiences: [my-api]
        forwardToken: true
        jwks:
          remote:
            url: https://idp.example.com/.well-known/jwks.json
            backendRef: { group: gateway.kgateway.dev, kind: Backend, name: idp }
```

## Choosing the trust source

`BackendConfigPolicy.spec.tls` takes **exactly one** trust source: `secretRef`, `files`, `wellKnownCACertificates` or `insecureSkipVerify`.

| Case | IdP certificate | `spec.tls` |
|---|---|---|
| **A. Public CA** | SaaS IdP such as Auth0 | `wellKnownCACertificates: System`, `sni: idp.example.com` |
| **B. Private CA** | corporate or self-hosted IdP signed by your own CA | `secretRef: idp-ca` (Secret with `ca.crt`), `sni`, optional `verifySubjectAltNames` |
| **C. mTLS to the IdP** | the IdP also requires a client certificate | `secretRef` to a Secret with the CA, the client certificate and the key. mTLS is the default when a certificate and key are present (`simpleTLS` unset) |
| do not use | | `insecureSkipVerify: true`, no verification |

### A. Public CA

```yaml
apiVersion: gateway.kgateway.dev/v1alpha1
kind: BackendConfigPolicy
metadata: { name: idp-tls, namespace: kgateway-system }
spec:
  targetRefs:
    - { group: gateway.kgateway.dev, kind: Backend, name: idp }
  tls:
    sni: idp.example.com
    wellKnownCACertificates: System
```

### B. Private CA

```yaml
apiVersion: v1
kind: Secret
metadata: { name: idp-ca, namespace: kgateway-system }   # same namespace as the policy
type: Opaque
stringData:
  ca.crt: |
    -----BEGIN CERTIFICATE-----
    ...your root CA...
    -----END CERTIFICATE-----
---
apiVersion: gateway.kgateway.dev/v1alpha1
kind: BackendConfigPolicy
metadata: { name: idp-tls, namespace: kgateway-system }
spec:
  targetRefs:
    - { group: gateway.kgateway.dev, kind: Backend, name: idp }
  tls:
    sni: idp.example.com
    secretRef: { name: idp-ca }
    verifySubjectAltNames: [idp.example.com]   # optional, needs ca.crt in the Secret
```

### C. mTLS to the IdP

Same as B, with the client certificate and key added to the Secret. The key names for the client certificate are not shown in the docs used here. Check them with `kubectl explain` and the kgateway backend TLS docs before using this.

## Pitfalls (from the API reference)

| Pitfall | Effect |
|---|---|
| Secret without `ca.crt` | TLS is set up, but the IdP certificate is **not verified** |
| Neither `sni` nor `verifySubjectAltNames` with `wellKnownCACertificates: System` | any publicly trusted certificate is accepted, **whatever name it was issued for** |
| `secretRef` has no `namespace` field | the Secret must be in the same namespace as the `BackendConfigPolicy` |
| `insecureSkipVerify: true` | anyone on the path could serve fake signing keys, and kgateway would then accept forged tokens |
| Cluster has no outbound internet | the JWKS fetch fails, and every request gets 401 |

Why it matters: the JWKS holds the public keys that kgateway trusts. If the TLS check is weak, an attacker who can intercept that connection can supply their own keys and sign tokens kgateway will accept.

Sources: kgateway.dev/docs/envoy/latest/reference/api/ (`TLS`, `BackendConfigPolicy`), kgateway.dev/docs/envoy/latest/security/backend-tls/, kgateway.dev/docs/envoy/latest/security/oauth/auth0/setup/, `kubectl explain backendconfigpolicy.spec.tls`.
