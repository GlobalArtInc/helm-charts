# cert-manager-webhook-keel

A [cert-manager](https://cert-manager.io) DNS-01 webhook that writes the challenge TXT records through the HTTP API of a [Keel](https://github.com/GlobalArtInc/keel) installation. The solver's source and its own documentation are in [`integrations/cert-manager`](https://github.com/GlobalArtInc/keel/tree/main/integrations/cert-manager) of the Keel repository.

The chart deploys the webhook as an extension API server: a Deployment, a Service, an `APIService` for the group `acme.keel.globalart.dev`, a self-signed CA and a serving certificate issued by cert-manager, and the RBAC the webhook needs. The webhook may `get` only the Secrets named in `tokenSecretNames`, only in `certManager.namespace`; it cannot list or watch Secrets.

## Requirements

| | |
|---|---|
| Kubernetes | 1.26 or newer |
| cert-manager | Installed in `certManager.namespace`, running as `certManager.serviceAccountName`. |
| Keel | An installation reachable over HTTPS from the pods, and an API token for the four DNS functions the solver calls. |

## Install

Issue the token in Keel and store it in the namespace of cert-manager under one of the `tokenSecretNames`:

```console
keel ctl auth.token.create name=cert-manager \
  'scope={"functions":["dns.zone.list","dns.record.list","dns.record.create","dns.record.delete"]}' \
  'ipAllow=["192.0.2.10/32","192.0.2.11/32"]' \
  --as <login> --out json
kubectl -n cert-manager create secret generic keel-dns01 --from-literal=token=kat_...
```

A token sees the zones its login sees: prefer a `user` login in the account that owns the zones over an administrator, and limit the token with `ipAllow` to the addresses the cluster nodes reach Keel from.

Install the chart:

```console
helm repo add globalart https://globalartinc.github.io/helm-charts
helm upgrade --install cert-manager-webhook-keel globalart/cert-manager-webhook-keel -n cert-manager
```

Reference the solver from a `ClusterIssuer`:

```yaml
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata:
  name: letsencrypt
spec:
  acme:
    server: https://acme-v02.api.letsencrypt.org/directory
    email: hostmaster@example.net
    privateKeySecretRef:
      name: letsencrypt-account
    solvers:
      - dns01:
          webhook:
            groupName: acme.keel.globalart.dev
            solverName: keel
            config:
              url: https://keel.example.net:1500
              tokenSecretRef:
                name: keel-dns01
                key: token
```

A `ClusterIssuer` reads the Secret from the cluster resource namespace of cert-manager. An `Issuer` in another namespace reads it from its own namespace, where the chart grants nothing, so it is not supported.

The resource names carry the chart name, and the API group is the chart's own, so the chart can run next to another DNS-01 webhook in the same namespace.

## Values

| Key | Default | Meaning |
|-----|---------|---------|
| `groupName` | `acme.keel.globalart.dev` | The API group the webhook serves; issuers name it in `groupName`. |
| `certManager.namespace` | `cert-manager` | Where cert-manager runs and where the token Secrets live. |
| `certManager.serviceAccountName` | `cert-manager` | The service account of cert-manager, allowed to call the webhook. |
| `tokenSecretNames` | `[keel-dns01]` | The only Secrets the webhook may read. Must not be empty. |
| `replicaCount` | `1` | Replicas of the webhook. |
| `image.repository` | `globalartltd/cert-manager-webhook-keel` | The image. |
| `image.tag` | `""` | The image tag; the chart's `appVersion` when empty. |
| `image.pullPolicy` | `IfNotPresent` | |
| `imagePullSecrets` | `[]` | |
| `securePort` | `8443` | The HTTPS port of the container. |
| `logLevel` | `2` | The verbosity passed as `--v`. |
| `service.type`, `service.port`, `service.annotations` | `ClusterIP`, `443`, `{}` | The Service the API server calls. |
| `pki.caDuration`, `pki.servingDuration` | `43800h`, `8760h` | Lifetimes of the CA and the serving certificate. |
| `resources` | requests `10m`/`48Mi`, limits `200m`/`128Mi` | |
| `startupProbe`, `livenessProbe`, `readinessProbe` | | Timing of the probes on `/healthz` over HTTPS. |
| `podSecurityContext`, `securityContext` | non-root `65532`, read-only root, no privilege escalation, all capabilities dropped, `RuntimeDefault` seccomp | |
| `podAnnotations`, `podLabels`, `priorityClassName`, `nodeSelector`, `tolerations`, `affinity` | empty | |
