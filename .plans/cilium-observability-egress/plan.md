---
status: in-progress
owner: repository owner
profile: STANDARD
topology: SOLO
base_sha: 9069e6569f94f8ab08ffcfe6214a3aae3d2664e3
branch: docs/cilium-export-24h-reading
worktree: .worktrees/docs/cilium-export-24h-reading
pr: "#6521, #6522, #6523, #6524, #6526, #6527, #6528, #6529, #6530, #6537, #6538, #6540, #6541, #6542, #6725, #6726, #6727, #6728, #6729"
started: 2026-11-30
updated: 2026-12-17
---

# Cilium: observability, egress control and a Tetragon pilot

## Goal

Use more of Cilium, but only where it pays off in this cluster:

1. See what the network does: Cilium and Hubble metrics in Prometheus and Grafana, and Hubble flows in the Hubble UI
   (behind Keycloak sign-in) or the `hubble` CLI.
2. Limit what the AI agent workspaces and the AI gateway can reach (egress), which plain `NetworkPolicy` cannot do by domain name.
3. Pilot Tetragon (runtime security) on the agent workspaces, in log-only mode, and decide on enforcement from the data.

Each phase is its own PR. Every merge deploys through ArgoCD and restarts or reconfigures the Cilium agents, so each one
needs the owner's consent at merge time (GITOPS_TRIGGER), with the impact statement from `tasks.md`.

## Current state (read-only checks, 2026-11-30)

- Cilium 1.20.5, Helm wrapper at `cluster/apps/core/cilium/`, `values.yaml` also used by the bootstrap helmfile
  (`provision/talos/apps/helmfile.yaml`, which installs `prometheus-operator-crds` first).
- kube-proxy replacement on, VXLAN tunnel, Kubernetes IPAM (10.244.0.0/16), LB IPAM with pools `pool` (.20-.50) and
  `coder-pool` (.51-.59), L2 announcements on the mc nodes only, `cni.exclusive: false` for Multus.
- Hubble is on in the agent; **no relay, no UI**. **No ServiceMonitor or PodMonitor** for Cilium, so nothing in Prometheus.
- Policy: 12 repo-owned `NetworkPolicy` objects, all ingress-only (`ai`, `llm`, `honcho`, `agent-workspaces`,
  `dev-workspace`, `nextcloud`), plus the ones ArgoCD and Rook ship. No `CiliumNetworkPolicy`, no egress rules.
  `docs/src/k8s/ai-gateway.md` states there is no egress policy because LiteLLM must reach OpenRouter and ChatGPT.
- `cilium-envoy` runs on all four nodes (15-62 Mi) and is unused (no L7 rules).
- Agents use 350-440 Mi each. nv1 has about 1.3 GiB node headroom (see `docs/src/k8s/nv1-jetson.md`).
- Workload isolation (Talos `sandboxd`) is on for all nodes: pods run in a separate PID and mount namespace.
- `hubble` and `tetra` CLIs are not in the devcontainer. Port-forwards go through the owner's elevated session.

## Decisions

| #   | Decision                                                                                                                                                                                                                                  | Why                                                                                                                                                                                                               |
| --- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| D1  | Phases ship in order 1 → 4; phase 3 starts only after at least 7 days of Hubble data from phase 1                                                                                                                                         | Egress rules written from observed flows, not guesses                                                                                                                                                             |
| D2  | Hubble metrics use namespace-level context only (no pod labels)                                                                                                                                                                           | Keeps Prometheus label cardinality small                                                                                                                                                                          |
| D3  | Hubble UI is added (phase 1b) on `envoy-internal` only, behind Keycloak sign-in through an Envoy Gateway `SecurityPolicy` (OIDC), limited to the owner; no public route                                                                   | Hubble UI has no login of its own and shows flows for every namespace; same reasoning as "Grafana: no anonymous access". `SecurityPolicy` is native to Envoy Gateway v1.10, so no oauth2-proxy                    |
| D4  | Relay, Tetragon and any new Deployment stay off nv1                                                                                                                                                                                       | nv1 memory headroom                                                                                                                                                                                               |
| D5  | Egress for the workspaces: allow internet minus private ranges, plus an explicit in-cluster list; deny the LAN by default                                                                                                                 | The agents run arbitrary code; the LAN (router, NAS, Home Assistant) is the asset to protect                                                                                                                      |
| D6  | LiteLLM egress by domain (`toFQDNs`) taken from observed DNS, plus its in-cluster targets                                                                                                                                                 | Replaces "no egress policy" in the AI gateway doc                                                                                                                                                                 |
| D7  | Tetragon runs log-only (`Post` actions, no `Sigkill`/`Override`) for at least 3 weeks; enforcement is a separate owner decision                                                                                                           | Kill rules can break workloads; the pilot must show the `sandboxd` interaction is sound first                                                                                                                     |
| D8  | Not doing: mutual auth (SPIRE), WireGuard/IPsec or ztunnel encryption, Cilium Gateway API, traffic management, BGP, ClusterMesh, native routing                                                                                           | Solve problems this single-owner, single-LAN cluster does not have, or cost nv1 memory; native routing stays a possible later TODO item                                                                           |
| D9  | L7 HTTP visibility only for LiteLLM, optional, after phase 1 (dropped 2026-12-01, see Progress)                                                                                                                                           | Uses the already-running Envoy; L7 redirect has streaming risk (see risks)                                                                                                                                        |
| D11 | Task 1.8 collects egress destinations through the Hubble dynamic exporter, writing to the agent's stdout so Alloy ships the flows to Loki, for 14 days; the exporter stays enabled afterwards with no active flow log (owner, 2026-12-15) | The relay keeps about 30 s of flows and the metrics carry no destinations, and a recording held in the dev workspace stops when that pod restarts. Changing the exporter's ConfigMap later needs no agent restart |
| D12 | DNS-visibility `CiliumNetworkPolicy` for the workspace pods and the LiteLLM pods before the export, with `enableDefaultDeny.egress: false` (owner, 2026-12-15)                                                                            | Without a `dns` rule no DNS proxy runs and Hubble sees no query names, and D6 needs domains. The policy blocks nothing; phase 3 replaces it                                                                       |
| D10 | Hubble TLS moves from the chart's `certgen` CronJob to cert-manager (phase 1c), with a long-lived CA and an expiry alert                                                                                                                  | `certgen` never renews its CA: from one year before CA expiry every leaf issuance fails (seen 2026-11-30). cert-manager is already in the cluster and renews leaves on its own                                    |

## Phases

| Phase | Deliverable                                                                    | PR           |
| ----- | ------------------------------------------------------------------------------ | ------------ |
| 1     | Metrics, ServiceMonitors, dashboards, Hubble relay, `hubble` CLI task          | #6522        |
| 1.8   | Flow export to Loki (D11) and DNS-visibility policies (D12), 14-day survey     | #6725, #6726 |
| 1b    | Hubble UI with Keycloak sign-in on `envoy-internal`                            | #6528        |
| 1c    | Hubble TLS from cert-manager instead of the `certgen` CronJob, CA expiry alert | #6526        |
| 2     | (optional) L7 HTTP visibility on LiteLLM ingress — dropped 2026-12-01          | #6538        |
| 3     | Egress `CiliumNetworkPolicy` for workspaces and LiteLLM                        | —            |
| 4     | Tetragon pilot, log-only, workspace namespaces, events to Loki                 | —            |
| 5     | Docs, skill update, archive                                                    | —            |

Details, checks and rollback per task are in [tasks.md](tasks.md).

## Progress

- 2026-11-30: plan approved by the owner (plan PR #6521 merged). Phase 1 on `feat/cilium-metrics-hubble-relay`.
- Phase 1 findings: every chart key exists in 1.20.5 (`dashboards`, `operator.dashboards`, `hubble.metrics.dashboards`,
  `hubble.relay.prometheus.serviceMonitor` as well). The Grafana sidecar already watches `grafana_dashboard: "1"` in
  all namespaces, which is Cilium's default, so `prometheus-stack` needs no change. `hubble.export.static.filePath`
  documents no `stdout` option, so flow export to Loki stays out of scope. nv1's `nvidia.com/gpu` NoSchedule taint
  already keeps the relay off it; the explicit node affinity is kept as a second guard (setting `affinity` replaces the
  chart's pod affinity to a cilium agent, so it is repeated).
- Phase 1 render diff: agent DaemonSet pod template gains host ports 9962 and 9965 (the agent rolls); operator loses its
  `prometheus.io` annotations; `cilium-envoy` unchanged; the hubble cert Job gets a new name hash (relay certificates).
- 2026-11-30, phase 1 live (#6522 merged): agents rolled on all four nodes within a minute. Metrics, ServiceMonitors and
  dashboards work; numbers in [evidence.md](evidence.md). `hubble-relay` stayed in ContainerCreating: the new
  `hubble-generate-certs` Job failed because the `cilium-ca` CA (created about three years earlier, expiring
  2027-11-21) had less than the 1-year leaf validity left, and `certgen` refuses a leaf that outlives its CA. The
  scheduled renewals on 2027-01-01 and 2027-05-01 would have failed the same way and the Hubble server certificates
  would have expired around 2027-09-01, so the relay only surfaced it early.
- 2026-11-30, CA replaced with the owner's consent (DESTRUCTIVE class, owner took the backup of `cilium-ca`): deleted
  Secret `cilium-ca` and the failed Job; ArgoCD recreated the Job, which generated a new 3-year CA (until about
  2029-11-30) and new 1-year `hubble-server-certs` and `hubble-relay-client-certs`. The agents reloaded the server
  certificates without a restart; the relay connected over TLS to all four agents; the cilium app is Healthy.
  Remaining: the cilium app is OutOfSync only because the orphaned old Job `hubble-generate-certs-77a6ab45b1` is no
  longer rendered and the app does not prune; deleted with the owner's consent the same day (task 1.9), app Synced. Phase 1c removes the CA expiry problem for good (D10).

- 2026-11-30, phase 1c: writing the bootstrap override showed the bootstrap helmfile could not run at all (no
  `CLUSTER_DIR` exported, paths without `apps/`, wrapper values passed unwrapped so every setting was ignored, CoreDNS
  release missing while `kubelet-csr-approver` needed it, so ArgoCD would have had no DNS). Owner chose a separate fix
  PR first (`fix/bootstrap-helmfile-values`, with `task lint:bootstrap` in CI); phase 1c builds on it. The phase 1c
  render changes no pod template, so its merge restarts no Cilium pod; only the certificate Secrets are rewritten.

- 2026-11-30, phase 1c live: #6525 (bootstrap helmfile fix) and #6526 merged. cert-manager issued the Hubble CA and
  leaves within seconds; no Cilium or relay pod restarted; the relay served flows from several agents under the new
  certificates; cert-manager is scraped and the certificate alerts are loaded. The owner deleted the `certgen`
  leftovers and Secret `cilium-ca`; the cilium app is Synced and Healthy. Details in [evidence.md](evidence.md).

- 2026-11-30, phase 1b live: #6528 added Hubble UI behind Keycloak; the owner got `RBAC: access denied` because
  `hubble-admins` is a client role of `hubble-ui` (`resource_access.hubble-ui.roles`), not a group. #6529 changed
  the rule; the owner signed in and sees flows. Details in [evidence.md](evidence.md).

- 2026-12-01, phase 2.1 on `feat/litellm-l7-visibility`: the owner chose phase 2 and left 1.11 open, to be revisited
  after phase 2. The CNP mirrors the `litellm` NetworkPolicy's sources; the NetworkPolicy stays as the access control.
  The Cilium 1.20.5 source (`pkg/envoy/model.go`, `pkg/envoy/config/config.go`) shows what the redirect brings for
  every request to port 4000: route `RetryOn: 5xx` with `envoy.httpRetryCount` (default 3) retries, request timeout
  1 hour, stream idle timeout 5 minutes (`envoy.streamIdleTimeoutDurationSeconds`). Envoy retries only before it has
  sent response bytes, so a running stream is not retried, but a 5xx from LiteLLM (provider error after its own retry
  and fallbacks) can be sent to LiteLLM up to 3 more times. The kubelet probes on 4000 come from the host identity and
  are expected to bypass the proxy; check the pod stays Ready after merge.
- 2026-12-01: the owner chose `envoy.httpRetryCount: 0`, as a separate PR first (#6537, task 2.0). The setting
  applies only to L7 policy traffic (no `CiliumEnvoyConfig`, Cilium Ingress or Gateway API here). It changes only the
  `cilium-config` ConfigMap (`rollOutCiliumPods: false`), so the agents must be restarted by hand, with consent,
  before the LiteLLM policy merges.
- 2026-12-01: #6537 merged; ArgoCD applied `http-retry-count: "0"`; the owner approved
  `kubectl -n kube-system rollout restart ds/cilium`. The agents on mc1, mc2, mc3 and nv1 restarted one at a time
  without errors, each start-up log shows `http-retry-count='0'`; cilium-envoy, hubble-relay and LiteLLM unaffected;
  the cilium app stayed Synced and Healthy.
- 2026-12-01, phase 2 live and dropped: #6538 merged at 10:46 UTC. Cilium accepted the CNP and opened the HTTP
  listener on mc3; Hubble showed L7 records; real client traffic (Hermes and Honcho, 11:31) all succeeded; no drops,
  no 5xx (`evidence.md`). Found: LiteLLM logged every client as 10.244.2.106, mc3's `CiliumInternalIP`. The Cilium
  1.20.5 source shows why and that no setting changes it: `pkg/proxy/envoyproxy.go` uses the original source address
  for egress redirects only, and the HTTP listener sets `SkipXffAppend: true` (`pkg/envoy/model.go`). Phase 3 would
  not change it (its policies are L3/L4 and do not touch LiteLLM's ingress). The owner weighed it and dropped phase
  2: the per-request view duplicates LiteLLM's own metrics and spend logs per team and key, Hubble keeps about a
  minute of flows so it is a live view only, and the redirect adds a hop, a 5-minute idle cut and a second policy
  to keep in step. Task 1.11 applies again as first written; `httpRetryCount: 0` stays.
- 2026-12-01: #6540 merged and the CNP deleted with the owner's consent (task 2.4). Task 1.11: no Cilium dashboard
  (6 rendered) and no repo rule or dashboard uses `envoy_*`; Prometheus had 8,211 `cilium-envoy` series (about 2,000
  per node, mostly `envoy_cluster`, `envoy_http` and `envoy_listener` histograms). The ServiceMonitor now keeps
  `envoy_server_*` and `envoy_cilium_*` only (278 series); the render changes only that ServiceMonitor.
- 2026-12-01: #6541 merged; 90 s later `job=cilium-envoy` had 261 series (8,211 before), all four targets up
  (`evidence.md`).
- 2026-12-01: handoff for the next session written to `handoff.md`: resume at 1.8, which needs the owner to choose
  how to collect destinations (no 7-day Hubble history).
- 2026-12-15, task 1.8 resumed. From this workspace (now a pod in `dev-workspace`, no port-forward permission) the
  `hubble` CLI reaches `hubble-relay.kube-system.svc:80` directly: 4/4 nodes, 16,380-flow buffer at about 540 flows/s,
  so about 30 s of history. The owner chose flow export (option 3), since a recording held in the workspace stops when
  that pod restarts. Findings that shaped the design:
  - **Correction to the phase 1 finding:** the exporter does accept `stdout`. The chart does not document it, but in
    the 1.20.5 source both the static exporter (`pkg/hubble/exporter/cell/cell.go`, flag help: "By specifying `stdout`
    the flows are logged") and the dynamic one (`pkg/hubble/exporter/config.go`) skip the file writer for `stdout`.
    The flows then land in the `cilium-agent` container log, which Alloy `k8s-logs` already ships to Loki.
  - The dynamic exporter (`hubble.export.dynamic`) reads `cilium-flowlog-config` every few seconds; a change to its
    content needs no agent restart, and a config that fails to parse is logged (`Failed to parse dynamic exporter
config`) and ignored. A flow log stops writing after its `end` time (`FlowLogConfig.IsActive`). Turning the
    dynamic exporter on adds a ConfigMap volume to the agent pod, so that merge rolls the agents once. Filters are
    protojson `FlowFilter`s (snake_case, enums as strings).
  - Hubble has no DNS data at all: `hubble_dns_queries_total` has no series, because without a `dns` rule no DNS
    proxy runs. The CNP field `enableDefaultDeny.egress: false` (in the 1.20.5 CRD) lets a policy add the `dns` rule
    without default-deny egress (D12).
  - Prometheus over 7 days, new TCP connections (`hubble_tcp_flags_total{flag="SYN"}` by source): `ai` 0.39/s, the
    workspaces below the top ten, so the filtered export should be small.
  - Alloy `k8s-logs` runs on mc1 to mc3 only: it tolerates the old `nv` taint, and nv1 now carries
    `nvidia.com/gpu`. No surveyed pod runs on nv1 today; the gap is fixed in #6727.
  - Two PRs: `feat/cilium-flow-export` (cilium values: dynamic exporter, flow log `egress-survey` to stdout until
    2026-12-30T00:00Z; this plan update) and `feat/cilium-dns-visibility` (CNP `dns-visibility` in `dev-workspace`,
    `agent-workspaces` and for the LiteLLM pods in `ai`). Render of the first: `cilium-config` gains
    `hubble-flowlogs-config-path`, a new ConfigMap `cilium-flowlog-config`, and the agent DaemonSet gains an optional
    read-only volume `hubble-flowlog-config`.
- 2026-12-15, live: #6727 (Alloy on nv1), #6725 (DNS visibility) and #6726 (flow export) merged 15:21-15:23 UTC;
  every app Synced and Healthy. The agents rolled on all four nodes in about 90 s; the only errors were
  `cilium-health` socket refusals during start-up, gone by 15:23:27. The three `dns-visibility` CNPs are Valid; DNS
  from the dev workspace works and Hubble now shows query names. The agents loaded `egress-survey` without a parse
  error. Alloy runs 4/4 and Loki has logs from nv1 pods. LiteLLM logged no error and its exported egress shows
  `openrouter.ai` 443, Dragonfly, Postgres and `llama-server`. **Volume too high:** 6.7 MB in 5 minutes (about
  1.9 GB a day), 89 % from mc3 where the workspaces run, mostly DNS: L7 DNS records, the redirects to the DNS proxy
  and the packets to CoreDNS, plus every TCP state change. Policy-verdict events (type 5) carry what the survey
  needs: one record per new connection with verdict, destination and `destination_names`. The follow-up
  `fix/cilium-flow-export-filter` keeps only those and leaves out lookups to CoreDNS; the render changes only
  ConfigMap `cilium-flowlog-config`, so no agent restarts.
- 2026-12-15, #6728 live: the agents re-read the filter 15:30:27-15:31:04 without a restart; in the first 89 s the
  export wrote 23 lines (15.5 KB, about 15 MB a day) and no trace events (`evidence.md`). The 24-hour reading is
  handed off in [handoff.md](handoff.md).
- 2026-12-17, task 1.8c2 done: the first 24 h after #6728 wrote 8.3 MiB and 13,843 lines (all policy verdicts,
  `L3_L4`, no trace events; 72 % from `dev-workspace`), about 1.4 % of Loki's 597 MiB that day. The survey runs to
  `end` (2026-12-30T00:00Z) unchanged; 1.8d is handed off in [handoff.md](handoff.md).

## Phase 1c design (task 1c.1, 2026-11-30)

Facts it rests on: chart 1.20.5 `templates/hubble/tls-certmanager/` renders a `Certificate` for `hubble-server-certs`
and, with the relay on, `hubble-relay-client-certs` (later also the UI client certificate), each signed by
`hubble.tls.auto.certManagerIssuerRef`, with `duration` = `certValidityDuration` days and leaf key
`rotationPolicy: Always`. The agents trust the `ca.crt` in `hubble-server-certs`, the relay the one in
`hubble-relay-client-certs`. With `certmanager` nothing renders `cilium-ca` or the `certgen` CronJob. cert-manager is
v1.21.3 (static manifest in `cluster/apps/system/cert-manager/`), has no ServiceMonitor today, and the repo already runs
a self-signed CA this way for the Bitwarden SDK server (`cluster/apps/system/external-secrets/templates/certs.yaml`,
10-year CA after a 90-day CA broke verification).

- **CA location.** In the cilium app, `cluster/apps/core/cilium/templates/hubble-ca.yaml`: a namespaced
  `Issuer` `hubble-selfsigned` (`selfSigned`), a `Certificate` `hubble-ca` (`isCA`, 10 years, `renewBefore` 1 year,
  ECDSA P-256, Secret `hubble-ca`) and a namespaced `Issuer` `hubble-ca-issuer` (`ca.secretName: hubble-ca`).
  Namespaced, not a `ClusterIssuer`, so the CA key stays in `kube-system` and no other namespace can sign with it.
  These templates are rendered only by ArgoCD; the bootstrap helmfile installs the upstream chart and never sees them.
- **CA renewal.** The CA `Certificate` sets `privateKey.rotationPolicy: Never`. A renewal then keeps the key and the
  subject, so leaves signed before the renewal still verify against the new CA certificate, and agents and relay
  never distrust each other. cert-manager 1.18 and later default to `Always`, so it must be explicit. No
  trust-manager needed. Leaves keep the chart's 1-year duration; cert-manager renews them after two thirds.
- **Bootstrap.** `provision/talos/apps/helmfile.yaml` adds an inline override `hubble.tls.auto.method: cronJob` for
  the cilium release, because cert-manager does not exist yet and the chart would render `Certificate` objects.
  `certgen` makes working certificates until ArgoCD takes over. Two manual steps follow, written into
  `docs/src/k8s/bootstrap.md` like the Rook Ceph one: if the cilium app's first auto-sync fails on the missing
  cert-manager CRDs, sync it by hand once cert-manager is Healthy (ArgoCD does not retry the same revision after its
  5 retries); then delete the bootstrap `certgen` CronJob, Job, ServiceAccount, Role and RoleBinding, because a
  leftover CronJob would overwrite cert-manager's Secrets every four months.
- **Migration (this cluster).** On merge ArgoCD creates the issuers and Certificates; cert-manager writes new
  certificates into the existing `hubble-server-certs` and `hubble-relay-client-certs`. The relay may lose its agent
  connections for a minute or two until both sides have the new files. Afterwards, with consent: delete CronJob and
  Jobs `hubble-generate-certs*`, ServiceAccount, Role and RoleBinding `hubble-generate-certs`, and Secret `cilium-ca`
  (prune is off).
- **`ignoreDifferences`.** The four entries in `cluster/apps/core/cilium/app-config.yaml` (`hubble-ca-cert`,
  `hubble-relay-client-certs`, `hubble-server-certs`, `cilium-ca`) are left from the chart's `helm` method, which
  rendered those objects; neither `cronJob` (0 Secrets rendered today) nor `certmanager` renders them. Remove them.
- **Alert.** A ServiceMonitor for cert-manager (Service `cert-manager`, port `http-metrics` 9402) in the cert-manager
  app, and a `PrometheusRule` in `cluster/apps/system/prometheus-stack/templates/` with promtool tests in its `tests/`:
  certificate expiring within 21 days (Let's Encrypt and Bitwarden leaves renew 30 days ahead, so this means renewal
  has failed for 9 days), and certificate not Ready for an hour.

## Risks

- **Hubble UI exposure.** It shows all flows (namespaces, pods, DNS names) to whoever reaches it. Mitigation: internal
  route only, OIDC on every request, owner-only authorization (D3). If claim-based authorization is not available for
  OIDC in Envoy Gateway v1.10, the Keycloak client restriction is the only gate; plan.md records which is in force.
- **OIDC dependency.** If Keycloak is down, the UI is unreachable; the `hubble` CLI over a port-forward still works.
- **Hubble TLS CA expiry.** With the `certgen` method the CA is never renewed; issuance starts failing one year before
  it expires (next time from about 2028-11-30). `KubeJobFailed` fires 15 minutes after a failed renewal Job, and nothing
  watches the CA date itself. Phase 1c fixes both.
- **Agent restart on values change.** A Cilium values change rolls the agent DaemonSet. Pod traffic continues during an
  agent restart (BPF maps persist), but FQDN policies briefly lose DNS proxying. Merge outside busy hours.
- **ServiceMonitor render under ArgoCD and bootstrap.** The chart checks for the monitoring CRDs via Capabilities;
  `trustCRDsExist: true` may be needed for the objects to render. The render check in task 1.2 catches it.
- **Grafana sidecar scope.** Cilium's dashboard ConfigMaps land in `kube-system`; the sidecar must search that namespace.
- **Egress lockout.** A selected pod gets default-deny egress as soon as a CNP with egress rules selects it. Missing
  DNS, kube-apiserver or LiteLLM breaks agents. Mitigation: rules from Hubble data, one namespace at a time, revert PR ready.
- **L7 redirect.** Sending LiteLLM traffic through Envoy can affect long streaming responses (idle timeouts). Phase 2 is
  optional and verified with a long streaming request.
- **Tetragon and `sandboxd`.** eBPF hooks see all processes, but process ancestry and pod attribution under the separate
  PID namespace are unverified. Task 4.3 is a go/no-go gate.
- **Tetragon memory.** Typically 150-300 Mi per agent plus buffers; excluded from nv1 by D4.

## Rollback

Every phase is a git change: revert the PR and let ArgoCD apply it. Cilium objects that ArgoCD stops managing are not
pruned (`prune: false` on the cilium app), so a removed CNP or relay must also be deleted by hand, with consent.
