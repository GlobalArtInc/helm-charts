# hail

[Hail](https://github.com/GlobalArtInc/hail) is an open-source softphone with a self-hosted server: one Rust binary, `hail-server`, on PostgreSQL.

This chart deploys one Deployment of stateless `hail-server` replicas, the Services, and optionally a Gateway API route or an Ingress, a ServiceMonitor, a PodDisruptionBudget and a NetworkPolicy. Everything is configured through `HAIL_*` environment variables built from the values below. The chart renders no ConfigMap and no Secret.

## Requirements

| | |
|---|---|
| Kubernetes | 1.26 or newer |
| PostgreSQL | A database and a role for Hail, reachable from the pods. |
| Secret | The PostgreSQL connection URL (`postgres://` or `postgresql://`) in an existing Secret. |
| Gateway API | Only for `route.enabled`. With the default `route.listenerSet.enabled: true`, the gateway must support `ListenerSet`. |
| cert-manager | Only for `route.tls.certificate.enabled`. |
| Prometheus operator | Only for `monitoring.serviceMonitor.enabled`. |

## Install

Create the Secret with the database URL. The chart never takes the URL as a value.

```console
kubectl create namespace hail
kubectl create secret generic hail-db -n hail \
  --from-literal=url='postgres://hail:<password>@postgres.example.com:5432/hail'
```

Install the chart. The image defaults to `docker.io/globalartltd/hail-server` at the chart's `appVersion`.

```console
helm repo add globalart https://globalartinc.github.io/helm-charts
helm install hail globalart/hail -n hail \
  --set database.existingSecret.name=hail-db \
  --set database.existingSecret.key=url
```

Publish it through a gateway with a values file:

```yaml
database:
  existingSecret:
    name: hail-db
    key: url

route:
  enabled: true
  host: hail.example.com
  gateway:
    name: example-gateway
    namespace: envoy-gateway-system
  tls:
    certificate:
      enabled: true
      issuer: example-issuer
```

To check it without publishing anything:

```console
kubectl port-forward -n hail svc/hail 8080:8080
curl http://localhost:8080/readyz
```

## What it deploys

| Object | Name | Notes |
|---|---|---|
| Deployment | `<fullname>` | `replicaCount` replicas (2), rolling update with `maxUnavailable: 0`. Container ports `http` 8080 and `metrics` 9090. |
| Service | `<fullname>` | ClusterIP on 8080. Selects the server pods. |
| Service | `<fullname>-metrics` | ClusterIP on 9090, for the ServiceMonitor only. Nothing routes to it. |
| ServiceAccount | `<fullname>` | Created by default. |
| PodDisruptionBudget | `<fullname>` | Rendered when there is more than one replica. |
| HTTPRoute (two), ListenerSet, Certificate, ReferenceGrant | `<fullname>-route`, `<fullname>-redirect`, … | Only with `route.enabled`. See below. |
| Ingress | `<fullname>` | Only with `ingress.enabled`. |
| ServiceMonitor | `<fullname>` | Only with `monitoring.serviceMonitor.enabled`. |
| NetworkPolicy | `<fullname>` | Only with `networkPolicy.enabled`. |

The pods listen on fixed ports: 8080 for the server, including `/healthz` and `/readyz`; 9090 for `/metrics`. The chart does not expose the listen addresses, because the Service, the probes and the route depend on the ports.

The fullname is cut to 53 characters, so that the suffixes `-listeners`, `-metrics` and `-redirect` keep every resource name within the 63-character limit.

## Environment

| Variable | Set from |
|---|---|
| `HAIL_SERVER_LISTEN` | fixed, `0.0.0.0:8080` |
| `HAIL_SERVER_METRICS_LISTEN` | fixed, `0.0.0.0:9090` |
| `HAIL_SERVER_DRAIN_SECS` | `shutdown.drainSecs` |
| `HAIL_SERVER_SHUTDOWN_TIMEOUT_SECS` | `shutdown.timeoutSecs` |
| `HAIL_DATABASE_URL_FILE` | fixed, `/etc/hail/database/url`, the file the database Secret key is mounted as |
| `HAIL_DATABASE_MAX_CONNECTIONS` | `database.maxConnections` |
| `HAIL_LOG_LEVEL` | `log.level` |
| `HAIL_LOG_FORMAT` | `log.format` |

`extraEnv` refuses these names. The server warns about `HAIL_*` variables it does not know, so a misspelt one shows up in the log.

## Database and migrations

The database URL is read from an existing Secret, `database.existingSecret.name` and `.key`. The chart mounts the key as a read-only file at `/etc/hail/database/url` with mode `0440`, and `podSecurityContext.fsGroup` (65532) lets the non-root user read it. The URL never appears in the pod spec, the environment or the logs. The chart fails to render when the name or the key is empty.

There is no migration Job. Every pod applies pending migrations at start, and the migrator serialises concurrent runs with a PostgreSQL advisory lock. A pod answers `/readyz` with 503 until the schema is up to date, so it receives no traffic before that. Old and new replicas run side by side during an upgrade: keep each schema change backward compatible with the previous release.

The server reads the file once, at start. When you change the content of the Secret, for example after rotating the password, the pods do not restart by themselves: run `kubectl rollout restart deployment/<fullname>`.

Do not set `HAIL_DATABASE_URL` through `extraEnvFrom`: the server refuses the URL and the URL file together and does not start.

## Probes and shutdown

| Probe | Path | Default |
|---|---|---|
| startup | `/healthz` | every 5 s, up to 60 failures |
| readiness | `/readyz` | every 10 s, 3 failures |
| liveness | `/healthz` | every 15 s, 3 failures |

The startup probe checks only that the process has started: `/healthz` answers as soon as the listener is bound, before the connection to the database and while the migrations run, so it passes at once. What keeps a pod out of traffic until it is ready is the readiness probe on `/readyz`. A migration that hangs is not restarted by any probe: the pod stays not ready, so alert on pods that stay "not ready" after a rollout.

`/healthz` answers 200 always. `/readyz` answers 200 only when the migrations are done and the database answers, and 503 while starting, while the database is down and while draining.

On SIGTERM the server reports not ready for `shutdown.drainSecs` (5), then waits up to `shutdown.timeoutSecs` (30) for in-flight requests. `terminationGracePeriodSeconds` is computed as `drainSecs + timeoutSecs + marginSecs`, 5 + 30 + 10 = 45 by default. Set `terminationGracePeriodSeconds` to a number to override it; the chart fails to render when the number is less than 5 seconds above `drainSecs + timeoutSecs`.

## Routing through the Gateway API

With `route.enabled: true`, the chart renders:

- the HTTPRoute `<fullname>-route`, one rule that matches the path prefix `/` and sends it to the `<fullname>` Service on port 8080, with `route.timeouts.request` (60s) as the request timeout;
- with `route.redirect.enabled: true` (off by default), the HTTPRoute `<fullname>-redirect`, which answers on plain HTTP with a `RequestRedirect` to `https` and `route.redirect.statusCode` (301).

The metrics port is never routed. The path `/metrics` is not served on port 8080 either, because the server serves it on the metrics listener only.

The routes attach to a ListenerSet on the gateway by default, with an `https` listener on `route.listenerSet.ports.https` (443) and, for the redirect, an `http` listener on `route.listenerSet.ports.http` (80). The TLS handling is:

- `route.tls.secretName` names an existing TLS Secret for the host; the ListenerSet terminates TLS with it.
- `route.tls.certificate.enabled: true` orders a cert-manager Certificate from the ClusterIssuer `route.tls.certificate.issuer` into `route.tls.secretName`, or into `tls-<fullname>` when the name is empty. It needs the ListenerSet and a Secret in the release namespace, so the chart fails to render with it together with `route.listenerSet.enabled: false` or `route.tls.secretNamespace`.
- `route.tls.referenceGrant.enabled` (default `true`) creates a ReferenceGrant so the gateway can read the Secret, unless `route.tls.secretNamespace` points at another namespace. The chart does not create grants in that namespace.
- `route.listenerSet.enabled: false` attaches the routes to listeners that already exist on the gateway: `route.gateway.sectionName` for the route and `route.redirect.sectionName` (`http`) for the redirect. No ListenerSet and no TLS objects are rendered.

The gateway has to allow the ListenerSet in its `allowedListeners`. The redirect is off by default, because an `http` listener on a shared gateway has to be allowed first: enable it with `route.redirect.enabled: true` once the gateway accepts a listener on `route.listenerSet.ports.http`.

`route.gateway.name` has no default, so a route never attaches to a gateway by accident. `route.gateway.namespace` defaults to `envoy-gateway-system`.

## Publishing through an Ingress

`ingress.enabled: true` renders one Ingress with a single path `/` to the server. The hostname is `route.host`, so set it even when `route.enabled` is false. `ingress.className`, `ingress.annotations` and `ingress.tls.secretName` configure it.

## Scaling and availability

- `replicaCount` (2) sets the replica count. Replicas share one database and need no sticky sessions. Each replica holds up to `database.maxConnections` (10) connections, so mind the `max_connections` of PostgreSQL.
- `pdb.enabled` (true) with `pdb.minAvailable` (1) renders a PodDisruptionBudget when there is more than one replica. A count has to stay below `replicaCount`, or the chart fails to render.
- `antiAffinity.mode` (`soft`) prefers spreading the replicas over nodes by `antiAffinity.topologyKey`; `hard` requires it, so a pod stays Pending without a free node; `none` adds nothing. `affinity` and `topologySpreadConstraints` take full manifests and `affinity` replaces the built-in rule.

## Monitoring

- `monitoring.serviceMonitor.enabled` renders a ServiceMonitor that scrapes `/metrics` on the `metrics` port of the `<fullname>-metrics` Service every `interval`. It needs the `monitoring.coreos.com/v1` API; the chart fails to render without it. Set `labels` for the label your Prometheus selects on.
- `monitoring.podAnnotations.enabled` adds `prometheus.io/scrape`, `prometheus.io/port: "9090"` and `prometheus.io/path: /metrics` to the pods, for Prometheus setups without the operator.

## NetworkPolicy

`networkPolicy.enabled` renders one NetworkPolicy for the server pods, with both policy types:

- Ingress to 8080 from `networkPolicy.ingress.http.from`, by default the namespace `envoy-gateway-system`, and to 9090 from `networkPolicy.ingress.metrics.from`, by default the namespace `monitoring`. An empty list allows any source. Kubelet probes come from the node, and some CNIs filter them; if the probes fail after enabling the policy, add the node network as an `ipBlock` to `ingress.http.from`.
- Egress to DNS on 53 (UDP and TCP) to `networkPolicy.egress.dns.to`, by default the kube-dns pods in kube-system.
- Egress to PostgreSQL on `networkPolicy.egress.database.port` (5432) to `networkPolicy.egress.database.to`. The list is **required**: the chart fails to render with it empty.
- Egress to the internet is **closed by default**: the server needs only PostgreSQL. `networkPolicy.egress.internet.enabled: true` opens `networkPolicy.egress.internet.ports` (443 and 80) to `networkPolicy.egress.internet.cidr`, except the private ranges in `networkPolicy.egress.internet.except`.
- Further egress rules go in `networkPolicy.egress.extra`, as raw NetworkPolicyEgressRule entries.

Once a policy selects a pod, only the rules of that policy pass traffic for the pod.

## Security

- **Non-root.** The container runs as UID 65532 (the distroless `nonroot` user) with `runAsNonRoot: true`.
- **Read-only root filesystem.** `readOnlyRootFilesystem: true`. The server writes nothing to disk, so no writable volume is mounted.
- **No privilege.** `allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]`, `seccompProfile: RuntimeDefault`.
- **No API token.** `automountServiceAccountToken: false`. The server does not call the Kubernetes API.
- **Secrets by reference only.** The database URL is read from a Secret you create. The chart renders no Secret object and no value of a secret, and no `values.yaml` key takes one in plain text.
- **Plain values are plain.** `extraEnv` and the other values render into the manifests in plain text. Do not put a secret in them; use `extraEnvFrom` with a Secret.

## Values

`values.schema.json` rejects keys the chart does not have, so a misspelt key is reported by Helm.

| Key | Type | Default | Description |
|---|---|---|---|
| `nameOverride` | string | `""` | Overrides the chart name in resource names. |
| `fullnameOverride` | string | `""` | Overrides the full resource name. |
| `replicaCount` | integer | `2` | Server replicas. |
| `image.repository` | string | `docker.io/globalartltd/hail-server` | Image repository without a tag. |
| `image.tag` | string | `""` (appVersion) | Image tag. |
| `image.digest` | string | `""` | `sha256:<64 hex>`; when set, the image is pinned to it. |
| `image.pullPolicy` | string | `IfNotPresent` | `Always`, `IfNotPresent` or `Never`. |
| `imagePullSecrets` | list | `[]` | Image pull Secrets, by name. |
| `serviceAccount.create` | bool | `true` | Create the ServiceAccount named after the release. |
| `serviceAccount.name` | string | `""` | ServiceAccount name; `default` when not created and empty. |
| `serviceAccount.annotations` | map | `{}` | Annotations of the ServiceAccount. |
| `automountServiceAccountToken` | bool | `false` | Mount the API token into the pods. |
| `database.existingSecret.name` | string | `""` (**required**) | Existing Secret with the database URL. |
| `database.existingSecret.key` | string | `""` (**required**) | Key in that Secret, mounted as a file. |
| `database.maxConnections` | integer | `10` | Connections per replica, `HAIL_DATABASE_MAX_CONNECTIONS`. At least 1. |
| `log.level` | string | `info` | `error`, `warn`, `info`, `debug` or `trace`. |
| `log.format` | string | `json` | `json` or `text`. |
| `shutdown.drainSecs` | integer | `5` | Seconds not ready before the listeners close. |
| `shutdown.timeoutSecs` | integer | `30` | Seconds to wait for in-flight requests. |
| `shutdown.marginSecs` | integer | `10` | Added to the two above for `terminationGracePeriodSeconds`. |
| `terminationGracePeriodSeconds` | integer or null | `null` (45) | Pod grace period; `null` computes it. A number has to be at least 5 above `drainSecs + timeoutSecs`. |
| `probes.startup.periodSeconds`, `.timeoutSeconds`, `.failureThreshold` | integer | `5`, `3`, `60` | Startup probe on `/healthz`. |
| `probes.readiness.*` | integer | `10`, `3`, `3` | Readiness probe on `/readyz`. |
| `probes.liveness.*` | integer | `15`, `3`, `3` | Liveness probe on `/healthz`. |
| `resources` | object | requests `100m` CPU, `128Mi`; limit `512Mi` memory | Container resources. No CPU limit by default. |
| `podAnnotations` | map | `{}` | Annotations of the server pods. |
| `podLabels` | map | `{}` | Labels of the server pods. |
| `podSecurityContext` | object | `fsGroup: 65532` | Pod security context. Keep `fsGroup` so the non-root user reads the database Secret. |
| `securityContext` | object | non-root 65532, read-only root, no capabilities, `RuntimeDefault` seccomp | Container security context. |
| `extraEnv` | list | `[]` | Extra EnvVar entries. The names in Environment are refused. |
| `extraEnvFrom` | list | `[]` | Extra envFrom sources. |
| `extraVolumes` | list | `[]` | Extra volumes of the server pods. |
| `extraVolumeMounts` | list | `[]` | Extra mounts of the server container. |
| `nodeSelector` | map | `{}` | Node selector of the server pods. |
| `tolerations` | list | `[]` | Tolerations of the server pods. |
| `affinity` | object | `{}` | Full affinity of the server pods; replaces `antiAffinity` when set. |
| `antiAffinity.mode` | string | `soft` | `soft`, `hard` or `none`. |
| `antiAffinity.topologyKey` | string | `kubernetes.io/hostname` | Node label of the failure domain. |
| `topologySpreadConstraints` | list | `[]` | Topology spread constraints of the server pods. |
| `pdb.enabled` | bool | `true` | Render the PodDisruptionBudget when there is more than one replica. |
| `pdb.minAvailable` | integer or string | `1` | Count or a percentage up to `99%`; `100%` is refused; a count has to stay below `replicaCount`. |
| `route.enabled` | bool | `false` | Publish through the Gateway API. |
| `route.host` | string | `""` | Public hostname, lower case, no scheme or path. **Required** with `route.enabled` or `ingress.enabled`. |
| `route.gateway.name` | string | `""` | Gateway the route attaches to. **Required** with `route.enabled`. |
| `route.gateway.namespace` | string | `envoy-gateway-system` | Namespace of the Gateway. |
| `route.gateway.sectionName` | string | `""` | Listener to attach to; **required** with `route.listenerSet.enabled: false`. |
| `route.listenerSet.enabled` | bool | `true` | Attach through a ListenerSet this chart creates. |
| `route.listenerSet.ports.https` | integer | `443` | Port of the `https` listener of the ListenerSet. |
| `route.listenerSet.ports.http` | integer | `80` | Port of the `http` listener, used by the redirect. |
| `route.tls.secretName` | string | `""` | TLS Secret for the host. Required with the ListenerSet unless a certificate is ordered. |
| `route.tls.secretNamespace` | string | `""` | Namespace of a TLS Secret that lives elsewhere. |
| `route.tls.certificate.enabled` | bool | `false` | Order a cert-manager Certificate for the host. |
| `route.tls.certificate.issuer` | string | `""` | ClusterIssuer for that certificate. Required with `certificate.enabled`. |
| `route.tls.referenceGrant.enabled` | bool | `true` | Create the ReferenceGrant for a Secret in this namespace. |
| `route.tls.referenceGrant.name` | string | `""` | ReferenceGrant name; empty means `<fullname>-tls-read`. |
| `route.redirect.enabled` | bool | `false` | Redirect plain HTTP to https with a second HTTPRoute. |
| `route.redirect.sectionName` | string | `http` | Plain HTTP listener of the Gateway; used only without the ListenerSet. |
| `route.redirect.statusCode` | integer | `301` | `301` or `302`. |
| `route.annotations` | map | `{}` | Annotations of the HTTPRoutes. |
| `route.timeouts.request` | Gateway API duration | `60s` | Request timeout of the route rule. Units `ms`, `s`, `m`, `h`; `0s` means none. |
| `ingress.enabled` | bool | `false` | Publish through an Ingress; the host is `route.host`. |
| `ingress.className` | string | `""` | `ingressClassName`. |
| `ingress.annotations` | map | `{}` | Annotations of the Ingress. |
| `ingress.tls.secretName` | string | `""` | TLS Secret for the host; empty renders no TLS block. |
| `monitoring.serviceMonitor.enabled` | bool | `false` | Render a ServiceMonitor for the metrics port. |
| `monitoring.serviceMonitor.interval` | duration | `30s` | Scrape interval. |
| `monitoring.serviceMonitor.labels` | map | `{}` | Extra labels on the ServiceMonitor. |
| `monitoring.podAnnotations.enabled` | bool | `false` | Plain Prometheus scrape annotations on the pods. |
| `networkPolicy.enabled` | bool | `false` | Render the NetworkPolicy. Requires `egress.database.to`. |
| `networkPolicy.ingress.http.from` | list | namespace `envoy-gateway-system` | Sources of port 8080; empty allows any. |
| `networkPolicy.ingress.metrics.from` | list | namespace `monitoring` | Sources of port 9090; empty allows any. |
| `networkPolicy.egress.dns.enabled` | bool | `true` | Allow DNS. |
| `networkPolicy.egress.dns.to` | list | kube-dns in kube-system | DNS destinations. |
| `networkPolicy.egress.database.to` | list | `[]` | Database destinations. **Required** with `networkPolicy.enabled`. |
| `networkPolicy.egress.database.port` | integer | `5432` | Database port. |
| `networkPolicy.egress.internet.enabled` | bool | `false` | Allow egress to the internet. |
| `networkPolicy.egress.internet.cidr` | string | `0.0.0.0/0` | Destination CIDR of that rule. |
| `networkPolicy.egress.internet.except` | list | the three private IPv4 ranges | CIDRs excluded from it. |
| `networkPolicy.egress.internet.ports` | list | `[443, 80]` | TCP ports of that rule. |
| `networkPolicy.egress.extra` | list | `[]` | Further egress rules. |
| `global` | object | `{}` | Reserved by Helm for parent charts. |

## Upgrading

- A change to the pod template (image, environment, probes, resources) rolls the pods; `maxUnavailable: 0` keeps the old ones serving until the new ones are ready. A change to `replicaCount` only scales.
- New pods migrate the schema while the old ones still serve, so keep schema changes backward compatible across one release.

## Rendering the examples

The `ci/` folder holds four values files that the chart is rendered with in tests: `minimal-values.yaml`, `route-values.yaml`, `existing-listener-values.yaml` and `everything-values.yaml`. Each uses example names only.

```console
helm lint charts/hail -f charts/hail/ci/route-values.yaml
helm template hail charts/hail -f charts/hail/ci/everything-values.yaml --api-versions monitoring.coreos.com/v1
```
