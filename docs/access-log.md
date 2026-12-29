# Access log and request ID at the gateway

Tested on minikube, 2026-12-29 (kgateway v2.5.3, Istio 1.32.2). Both settings are in the gateway's `ListenerPolicy` (`manifests/common/local-replies.yaml`). Tests: `make test-access-log`, `make test-401`.

## One thin line per request

The gateway proxy writes one short JSON line for every request on its stdout. The detailed 401 line for the SIEM ([jwt-gateway.md](jwt-gateway.md#401-access-log-task-6-part-2)) stays as it was.

```
client ──► kgateway proxy (Envoy) ──► sidecar ──► service
                 │ stdout
                 ├─ every request ──► {"log_type":"access", time, status, flags, duration_ms, method, path, request_id}
                 └─ only 401s     ──► {"log_type":"auth_401", ... reason, client IP, route}
```

A 401 writes both lines with the same `request_id`. Count `log_type=access` for traffic, and keep the SIEM rule on `log_type=auth_401`.

```yaml
accessLog:
  - filter: { statusCodeFilter: { op: EQ, value: 401 } }   # detailed 401 line, unchanged
    fileSink: { ... }
  - fileSink:                                               # no filter: every request
      path: /dev/stdout
      jsonFormat:
        log_type: "access"
        time: "%START_TIME%"
        status: "%RESPONSE_CODE%"
        flags: "%RESPONSE_FLAGS%"
        duration_ms: "%DURATION%"
        method: "%REQ(:METHOD)%"
        path: "%PATH(NQ)%"          # no query string
        request_id: "%REQ(X-REQUEST-ID)%"
```

### Who produced the status: read `flags`

`flags` is Envoy's response flags. `-` means the response came from the service. Any other value means the gateway produced it.

```
                       status   flags
service answered        200      -        tested
service said no         422      -        tested  (business rule, from the service)
service returned 503    503      -        tested  (for example its external dependency failed)
gateway rejected JWT    401      -        tested  (auth_401 line: jwt_authn_*, no upstream)
no route                404      NR       tested
no healthy pod          503      UH       tested  (service scaled to 0)
cannot connect          503      UF       not tested
upstream timeout        504      UT       not tested
```

Tested lines (`make test-access-log`):

```
{"status":200,"flags":"-", "duration_ms":20,"method":"GET","path":"/v1/mobile/invoices/get","request_id":"a526..."}
{"status":401,"flags":"-", "duration_ms":0, "method":"GET","path":"/v1/mobile/invoices/get","request_id":"512c..."}
{"status":422,"flags":"-", "duration_ms":4, "method":"GET","path":"/status/422",            "request_id":"3ba1..."}
{"status":404,"flags":"NR","duration_ms":0, "method":"GET","path":"/no-such-route",         "request_id":"b96e..."}
{"status":503,"flags":"UH","duration_ms":17,"method":"GET","path":"/v1/mobile/invoices/get","request_id":"b648..."}
```

The test also checks that no query string and no token appear in any line.

### A service that gets 503 from an external API

```
client ◄─503── kgateway ◄─503── sidecar ◄─503── service ◄─503── external API
                  │
                  └─ {"status":503,"flags":"-",...}   "-": the gateway did not create it
```

The gateway passes the service's status and body through unchanged. The custom reply mapper only changes 401s that the gateway generates. Tested with httpbin `/status/503` standing in for the service: the client got `503` with `x-envoy-upstream-service-time` (the reply came from upstream), after one attempt, because the lab routes configure no retries.

### A real external call (tested)

An app in the mesh calls a payments stub that runs outside the cluster, and copies `x-request-id` onto that call. The app decides what the client sees.

```
client ─► kgateway ─JWT─► sidecar ─ext_authz─► app ──► external payments API (outside the cluster)

external   app returns                               gateway access line
200        200                                       status 200  flags -
503        503, x-error-code: PAYMENTS_UNAVAILABLE   status 503  flags -   ~20 ms
down       503, x-error-code: PAYMENTS_UNREACHABLE   status 503  flags -   ~2 s (app timeout)
```

`flags -` in every case: the error came from the app, not the gateway. `duration_ms` separates a fast external error from a timeout. One request ID appeared in the gateway line, the ext_authz line, the app log and the external stub's log, and in the stub only because the app copied the header (`make test-external`).

### Business errors

The line shows that the service refused (`422`, `flags -`), not which rule failed, because the gateway does not log bodies. If services return a short header such as `x-error-code`, one more field logs it: `error_code: "%RESP(X-ERROR-CODE)%"`. Not added yet.

## Request ID: the identifier across services

`x-request-id` is a standard Envoy header. The gateway proxy creates it when a request has none. By default Envoy also replaces a value sent by the client. The lab sets `preserveExternalRequestId: true`, so a caller's value is kept ([kgateway docs](https://kgateway.dev/docs/envoy/latest/traffic-management/header-control/request-id/)).

```
                      x-request-id = caller value if sent, else a UUID created at the gateway
                                   │
client ──(x-request-id?)────────► kgateway proxy (Envoy)
   ▲                               │  ├─ access line   "request_id"                         tested
   │                               │  └─ 401 only:     auth_401 line + 401 body "request_id" tested
   │ 401 body has it;              ▼
   │ 200 response has no header   sidecar ──check──► ext_authz   logs request_id + reason     tested
   │                               │
   │                               ▼
   └──────────────────────────── app   receives the same X-Request-Id                         tested
                                   │   must log it and copy it to its outbound calls          app's job
                                   ▼
                                 other services / external APIs (same id only if the app copied it)
```

| Case | Result |
|---|---|
| Caller sends `x-request-id` | kept: the app receives it, and it is the `request_id` in the access line, the 401 line and the 401 body |
| Caller sends none | the gateway generates a UUID, and the app receives the same value as the log |
| Default settings (before `preserveExternalRequestId`) | the caller's value was replaced, and it appeared in no log |
| 200 response | no `x-request-id` header to the client |

With `preserveExternalRequestId: true` the caller chooses the id, and any value is accepted. Use it only when a trusted proxy in front of the gateway sets the id, or when the callers are your own apps.

## Notes

- Keep `%PATH(NQ)%`. The default `WQ` logs the query string, which can carry personal data.
- Log no request headers except the request ID, so tokens never reach the log.
- One line per request has a cost. `runtimeFilter` (sampling) and `notHealthCheckFilter` exist in the CRD (`kubectl explain`), but are not tested.
- Pick one access log layer. With Istio sidecar access logs also on, every request is logged twice.

Sources: kgateway.dev/docs/envoy/latest/security/access-logging/, kgateway.dev/docs/envoy/latest/reference/api/ (`AccessLog`, `HTTPSettings`), Envoy access log usage (https://www.envoyproxy.io/docs/envoy/latest/configuration/observability/access_log/usage).
