# Cluster Bootstrap

This page documents how to bootstrap a fresh cluster from scratch.
The process is mostly automated via `task bootstrap:kubernetes`, with a small number
of deliberate manual gates for destructive or interactive operations.

## Prerequisites

### Cloudflare setup (one-time, before first bootstrap)

#### 1. Create a Cloudflare API token

Go to [Cloudflare API Tokens](https://dash.cloudflare.com/profile/api-tokens) and create a token
using the **Edit zone DNS** template:

- Name: `kubernetes`
- Permissions:
  - Zone → DNS → Edit
  - Account → Cloudflare Tunnel → Read
- Scope: limit to your account and zone

#### 2. Create the Cloudflare Tunnel

```sh
cloudflared tunnel login
cloudflared tunnel create --credentials-file cloudflare-tunnel.json kubernetes
```

The credentials file contains `AccountTag`, `TunnelID`, and `TunnelSecret`.

#### 3. Build the cloudflared ingress config

Create a `config.yaml` for `cloudflared` that routes tunnel traffic to the internal gateway.
See `cluster/apps/system/cloudflared/values.yaml` for the expected structure — the file is
stored verbatim as the `CLOUDFLARE_TUNNEL_INGRESS` secret.

#### 4. Create Bitwarden Secrets Manager entries

Create each secret in BWS and note its UUID. Then update the UUID in the referenced file.

| Secret name | Value | Referenced in (UUID) |
|---|---|---|
| `cloudflare-email` | Cloudflare account email | `bitwarden_secrets.tf` (`22151db9-…`) |
| `cloudflare-apikey` | API token from step 1 | `bitwarden_secrets.tf` (`b89913d7-…`) |
| `cloudflare-domain` | Domain name (e.g. `example.com`) | `bitwarden_secrets.tf` (`3080c3a1-…`) |
| `cloudflare-tunnel-id` | `TunnelID` from credentials JSON | `bitwarden_secrets.tf`, `cluster-secrets-externalsecret.yaml`, `cloudflared/externalsecret.yaml` (`50908d50-…`) |
| `cloudflare-account-tag` | `AccountTag` from credentials JSON | `cloudflared/externalsecret.yaml` (`46669c66-…`) |
| `cloudflare-tunnel-secret` | `TunnelSecret` from credentials JSON | `cloudflared/externalsecret.yaml` (`95af22e2-…`) |
| `cloudflare-tunnel-ingress` | Full `config.yaml` content from step 3 | `cloudflared/externalsecret.yaml` (`8f4d213f-…`) |

After creating each secret in BWS, replace the placeholder UUID in the referenced file with
the UUID BWS assigned.

#### 5. Run Terraform

```sh
cd provision/terraform/cloudflare
terraform init
terraform apply
```

This configures DNS records, WAF rules, and WARP private network routes.

---

Before running bootstrap:

- Talos machine configs generated: `task talos:init` (runs `task talos:generate` via `talosctl` + `envsubst`)
- `.envrc` sourced via `direnv` — the following env vars must be set:
  - `BWS_TOKEN` — Bitwarden Secrets Manager machine account token
  - `KUBECONFIG` — path to the kubeconfig file
  - `TALOSCONFIG` — path to `provision/talos/clusterconfig/talosconfig`
  - `BWS_PROJECT_ID` — required; the Bitwarden project that `.envrc` loads secrets from. Locally it comes from `.devcontainer/devcontainer.env` (rebuild the container after adding it); in the Coder workspace from the workspace's Kubernetes Secret. Unset or empty loads no secrets. `.envrc` holds no project identifier.
- All secrets stored in Bitwarden Secrets Manager with their UUIDs referenced in
  `cluster/apps/core/argocd/resources/cluster-secrets-externalsecret.yaml`
- Configuration committed and pushed to the `main` branch (ArgoCD reads from git)
- AdGuard Home has a manual DNS rewrite: `k8s.<private-domain> → 192.168.48.1`
  (the cluster VIP). This is required before phase 3 (`apps`) where `kubectl` first
  connects to `https://k8s.<private-domain>:6443`. External-dns will take over
  maintaining this entry once deployed, but it does not exist yet during bootstrap.

## Bootstrap sequence

### 1. Apply Talos config to nodes (manual)

```sh
talosctl apply-config --nodes 192.168.48.2 --insecure -f provision/talos/clusterconfig/home-mc1.yaml
talosctl apply-config --nodes 192.168.48.3 --insecure -f provision/talos/clusterconfig/home-mc2.yaml
talosctl apply-config --nodes 192.168.48.4 --insecure -f provision/talos/clusterconfig/home-mc3.yaml
```

Use `--insecure` on first boot before the cluster PKI is established.
On subsequent re-applies (e.g. config changes), omit `--insecure`.

### 2. Run the automated bootstrap

```sh
task bootstrap:kubernetes
```

This single command runs the following phases in sequence:

| Phase | Task | What happens |
| ----- | ---- | ------------ |
| 1 | `etcd` | Bootstraps the etcd leader; retries until the first control-plane node accepts the bootstrap call |
| 2 | `kubeconfig` | Fetches kubeconfig from Talos into `$KUBECONFIG` |
| 3 | `apps` | Runs helmfile (`provision/talos/apps/helmfile.yaml`) to install Cilium, CoreDNS and `kubelet-csr-approver` with the values of their ArgoCD apps; waits for all nodes `Ready` |
| 4 | `eso-bootstrap` | Creates the `external-secrets` namespace and injects `bitwarden-access-token` K8s Secret from `$BWS_TOKEN` |
| 5 | `rook` | Wipes Rook data directories (`/var/lib/rook`) and raw disk partition tables on every node |
| 6 | `argocd` | Creates an empty `cluster-secrets` placeholder Secret, applies the ArgoCD kustomize, applies the root `bootstrap-application.yaml`, and waits for `argocd-server` Available |

### Bootstrap helmfile

Talos installs neither a CNI nor CoreDNS (`KubeFlannelCNIConfig` removed, `KubeCoreDNSConfig` disabled), and ArgoCD
needs both: pod networking, and cluster DNS to reach GitHub. So `task bootstrap` installs Cilium, CoreDNS and
`kubelet-csr-approver` with helmfile first, and ArgoCD adopts them later.

- The releases use the same chart and values as the ArgoCD apps (`cluster/apps/core/cilium`,
  `cluster/apps/system/coredns`, `cluster/apps/system/kubelet-csr-approver`). Those apps are wrapper charts that nest
  the values under the dependency name, so `provision/talos/apps/app-values.yaml.gotmpl` reads each app's
  `values.yaml` and passes the inner map. A file passed as is would be silently ignored by the upstream chart.
- The task sets `CLUSTER_DIR` for the template.
- `task lint:bootstrap` (also run by the Manifest lint workflow) renders the helmfile and checks that the settings the
  cluster cannot start without arrive (Cilium kube-proxy replacement, IPAM, KubePrism address; the CoreDNS service IP;
  the approver's settings) and that each release's chart version equals its app's `Chart.yaml`. Renovate updates the
  two in separate PRs; merge them together.

Until 2026-11-30 the helmfile could not run: `CLUSTER_DIR` was never exported, the paths missed `apps/`, the values
were passed wrapped, and the CoreDNS release was gone while `kubelet-csr-approver` still needed it. No bootstrap had
run since those changes.

### Hubble TLS after bootstrap

The cilium app issues Hubble's certificates with cert-manager, which is not there when the helmfile runs, so the
helmfile overrides `hubble.tls.auto.method` to `cronJob` and `certgen` issues them first. When ArgoCD takes over:

1. If the `cilium` app's first auto-sync failed because the cert-manager CRDs (`Certificate`, `Issuer`) did not exist
   yet, sync it by hand once the `cert-manager` app is Healthy: ArgoCD does not retry an auto-sync of the same
   revision after its five retries.
2. Check `kubectl -n kube-system get certificate`: `hubble-ca`, `hubble-server-certs` and `hubble-relay-client-certs`
   Ready.
3. Delete the bootstrap `certgen` objects. The app no longer renders them and does not prune, and a leftover CronJob
   would overwrite cert-manager's Secrets every four months. The CronJob and its Jobs share the label
   `k8s-app=hubble-generate-certs`; the RBAC objects only the name (list with `get` before deleting):

   ```sh
   kubectl -n kube-system delete cronjob,job -l k8s-app=hubble-generate-certs
   kubectl -n kube-system delete serviceaccount,role,rolebinding hubble-generate-certs
   kubectl -n kube-system delete secret cilium-ca
   ```

### 3. Check Rook Ceph storage

Rook Ceph auto-syncs like every other app, with `prune` off, so there is no manual gate: as soon as
ArgoCD discovers the appsets it deploys the operator and the cluster, and the CephCluster formats
the disks wiped in the `rook` phase. Any disk Rook is allowed to use can be claimed without a
further step.

If `rook-ceph-cluster` fails because the operator's CRDs were not there yet, ArgoCD does not retry
an auto-sync of the same revision. Sync it by hand:

```sh
task argocd:login      # log in with local admin (see below)
task bootstrap:rook-sync
```

`rook-sync` syncs the operator first, waits for its deployment to be Available, then syncs the
cluster.

### 4. Log in to ArgoCD (local admin)

On first bootstrap OIDC is unavailable because Keycloak has not deployed yet.
A local `mmalyska` account is configured with admin rights as a fallback:

```sh
task argocd:login
# Select local credentials when prompted (not SSO)
```

Once Keycloak is deployed and its realm/client are configured, re-run `task argocd:login`
to switch to SSO login.

## Chicken-and-egg problems and how they are resolved

### Cilium before pods

Cilium is deployed as a DaemonSet before pod networking exists. Cilium pods start via
kubelet directly, configure the CNI plugin on each node's filesystem, and only then
does general pod networking become available. The `apps` phase waits for all nodes `Ready`
before proceeding.

### Bitwarden secrets before External Secrets Operator

ESO is an ArgoCD-managed system app and cannot run until ArgoCD is deployed. But ArgoCD's
repo-server CMP sidecar mounts the `cluster-secrets` K8s Secret as a required volume —
it won't start without it. This is resolved in two steps:

1. **`eso-bootstrap`** injects the `bitwarden-access-token` into `external-secrets` namespace
   so that ESO can authenticate with Bitwarden the moment it starts.
2. **`argocd`** pre-creates an empty `cluster-secrets` K8s Secret so the repo-server sidecar
   can mount it and start. Once ESO deploys (sync-wave `-5`, first among system apps) and
   processes the `cluster-secrets` ExternalSecret, the K8s Secret is populated with real values
   and Kubernetes automatically updates the running volume mount — no restart needed.

### Keycloak OIDC

ArgoCD is configured to use Keycloak for OIDC, but Keycloak itself is deployed by ArgoCD as
a system app. On first bootstrap, ArgoCD starts with OIDC failing (Keycloak not reachable).
The local `mmalyska` admin account works as a fallback until Keycloak is ready.

### k8s endpoint DNS before external-dns

`kubectl` connects to `https://k8s.<private-domain>:6443` (the cluster VIP at `192.168.48.1`)
starting at phase 3. The `DNSEndpoint` that registers this name in AdGuard lives in the
`adguard-dns` app, which is deployed by ArgoCD — which itself isn't running yet.
This is resolved by adding a **manual static rewrite** in AdGuard Home
(`k8s.<private-domain> → 192.168.48.1`) before bootstrap. Once external-dns deploys and
reconciles the `DNSEndpoint`, it takes ownership of the entry and the manual rewrite becomes
redundant.

### Rook Ceph disk initialization

Rook Ceph requires completely clean disks (no partition table, no filesystem metadata). The
`rook` phase runs wipe Jobs on every node before ArgoCD deploys the Rook operator, ensuring
disks are ready when the CephCluster resource is first reconciled.

## Post-bootstrap checklist

- [ ] `kubectl get nodes` — all 3 nodes `Ready`
- [ ] `task argocd:login` — ArgoCD accessible with local admin
- [ ] Rook Ceph operator + cluster synced (`task bootstrap:rook-sync` if the auto-sync failed)
- [ ] Hubble certificates Ready from cert-manager and bootstrap `certgen` objects deleted ("Hubble TLS after bootstrap")
- [ ] `kubectl -n rook-ceph get cephcluster` — CephCluster status `HEALTH_OK`
- [ ] Keycloak deployed and realm/client configured
- [ ] `task argocd:login` — SSO login works
- [ ] All ArgoCD apps `Synced` / `Healthy`

## Re-bootstrapping an existing cluster

If wiping and re-bootstrapping a cluster that previously had data:

1. Ensure Talos nodes are re-imaged or reset: `talosctl reset --nodes <ip> --graceful=false`
2. Re-apply Talos configs (step 1 above)
3. Run `task bootstrap:kubernetes` — all phases are idempotent except the rook wipe
   (which is intentionally destructive; it will wipe whatever is on the disks)
