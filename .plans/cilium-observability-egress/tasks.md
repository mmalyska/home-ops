# Tasks: Cilium observability, egress control and a Tetragon pilot

Rules for every task: work in a linked worktree; no secret values or private domain in any file; render before
committing; report each check as PASS, FAIL, NOT RUN (reason) or N/A. Merging any PR here deploys through ArgoCD and
needs the owner's fresh consent with the impact statement given in the task. No task runs a mutating command directly:
manual deletions after a revert are separate actions that need their own consent. Hubble port-forwards run in the
owner's elevated session; after phase 1b the owner can read flows in the Hubble UI instead.

Cilium app: `cluster/apps/core/cilium/` (values under the top-level `cilium:` key; the same `values.yaml` feeds the
bootstrap helmfile `provision/talos/apps/helmfile.yaml`). The cilium ArgoCD app has `prune: false`.

## Phase 1: metrics, dashboards, Hubble relay

- [x] **1.1 Check chart keys.** (Done, findings in plan.md "Progress".) Run `helm show values cilium/cilium --version 1.20.5` (repo `https://helm.cilium.io/`)
      and confirm the keys used in 1.2 exist: `prometheus.serviceMonitor.{enabled,trustCRDsExist}`,
      `operator.prometheus.serviceMonitor.enabled`, `envoy.prometheus.serviceMonitor.enabled`,
      `hubble.metrics.{enabled,serviceMonitor.enabled,enableOpenMetrics}`, `hubble.relay.*`, `dashboards.*`,
      `hubble.metrics.dashboards.*`, `hubble.ui.*` (resources, affinity; the chart offers an Ingress only, no
      HTTPRoute), and whether `hubble.export.static.filePath` accepts `stdout`.
      Done when: each key is confirmed or its replacement is written into this file.
- [x] **1.2 Values change.** In `cluster/apps/core/cilium/values.yaml` merge into the existing keys (do not duplicate
      `operator:`, `envoy:` or `hubble:`):

  - `prometheus.enabled: true`, `prometheus.serviceMonitor.enabled: true`, `trustCRDsExist: true`
  - `operator.prometheus.enabled: true` with `serviceMonitor.enabled: true`
  - `envoy.prometheus.serviceMonitor.enabled: true`
  - `hubble.metrics.enabled`: `dns`, `drop`, `tcp`, `flow`, `icmp` and
    `policy:sourceContext=namespace;destinationContext=namespace` (D2: namespace context only; use the same context
    options on `drop` and `flow` if the chart accepts them); `hubble.metrics.serviceMonitor.enabled: true`
  - `hubble.relay.enabled: true`, requests `cpu: 10m`, `memory: 64Mi`, affinity that keeps it off nv1 (D4)
  - `hubble.ui.enabled` stays `false` in this PR (the UI ships in phase 1b, D3)
  - `dashboards.enabled: true` and `hubble.metrics.dashboards.enabled: true`, label `grafana_dashboard`

  Done when: `helm template cilium cluster/apps/core/cilium -f cluster/apps/core/cilium/values.yaml -n kube-system`
  (after `helm dependency build`) renders four ServiceMonitors (agent, operator, envoy, hubble), a `hubble-relay`
  Deployment without nv1 placement, dashboard ConfigMaps, and no `hubble-ui`.

- [x] **1.3 Grafana sidecar scope.** (Done: sidecar label `grafana_dashboard`, value `1`, namespace ALL; no change.) In `cluster/apps/system/prometheus-stack/values.yaml` check that the Grafana
      dashboard sidecar label matches what Cilium emits and that it searches `kube-system` (`searchNamespace`). If not,
      either set the Cilium dashboards' namespace/label to match or widen the sidecar. Optionally put them in a
      "Cilium" folder like the existing `ai` and `device` providers.
      Done when: the rendered dashboard ConfigMaps would be picked up (state the evidence).
- [x] **1.4 Hubble CLI task.** (Done: `install:hubble`, v1.20.4; without sudo it installs to `~/.local/bin`, since the dev-workstation image has no sudo.) Add a `hubble` CLI install to `.taskfiles/cilium.yml` in the same pattern as
      `install:cli` (pinned version with a `# renovate: datasource=github-releases depName=cilium/hubble` comment,
      sha256 check, skip when an equal or newer client is installed).
      Done when: `task cilium:install` is idempotent locally and `task lint:all` shows no new findings.
- [x] **1.5 Checks.** `task lint:all`; `task lint:manifests -- cilium` (read the output, the task exits 0).
- [ ] **1.6 PR.** Commit on the branch; push and open the PR only on the owner's instruction.
      Impact statement for the merge: "Rolls the cilium agent DaemonSet and operator on all four nodes (brief per-node
      agent restart, pod traffic continues); adds hubble-relay, ServiceMonitors and dashboards. Rollback: revert;
      relay and ServiceMonitors then need manual deletion (prune is off)."
- [ ] **1.7 Live verification (after merge, read-only).** `kubectl -n kube-system get pods -l k8s-app=hubble-relay -o wide`
      (Running, not on nv1); Prometheus targets for cilium-agent, cilium-operator, cilium-envoy and hubble are up
      (prometheus-historical-queries skill); Grafana shows the Cilium and Hubble dashboards; count new series with
      `count({__name__=~"hubble_.*"})` and `count({__name__=~"cilium_.*"})` and record the numbers here.
      Until phase 1b is live, the owner, in the elevated session: `cilium hubble port-forward` then `hubble observe --verdict DROPPED --last 100`
      and `hubble observe -n agent-workspaces --last 100`; paste the output summary as evidence.
- [ ] **1.8 Observation window.** Leave at least 7 days (D1). Then, with the owner, collect for each of
      `agent-workspaces`, `dev-workspace`, `coder` (workspace pods only) and `ai` (litellm pods): distinct egress
      destinations (`hubble observe -n <ns> --type trace --traffic-direction egress -o jsonpb`, summarised to
      namespace/identity/port and DNS names from `hubble observe -n <ns> --protocol dns`). Record the summary in
      `.plans/cilium-observability-egress/evidence.md` (names and ports only, never the private domain: write
      `<private-domain>` instead).

## Phase 1b: Hubble UI behind Keycloak (separate PR, after phase 1 is live)

Decision D3: the UI is reachable on `envoy-internal` only and every request passes Keycloak sign-in through an Envoy
Gateway `SecurityPolicy` (OIDC). Hubble UI has no login of its own and shows flows for every namespace.

- [ ] **1b.1 Keycloak client (owner, manual).** In realm `home`, create a confidential OIDC client `hubble-ui` with
      redirect URI `https://hubble.<private-domain>/oauth2/callback` (the Envoy Gateway default callback path; confirm
      it in 1b.3) and a logout redirect back to the same host. Limit access to the owner: add a client role or group
      (for example `hubble-admins`) and a `groups` claim mapper, so 1b.3 can authorize on it. Store the client secret as
      a new Bitwarden Secrets Manager entry and tell the agent only its key name.
      Done when: the owner confirms the client exists and names the Bitwarden key.
- [ ] **1b.2 Chart values.** In `cluster/apps/core/cilium/values.yaml`: `hubble.ui.enabled: true`, requests for
      frontend and backend (start `cpu: 10m`, `memory: 64Mi` each), affinity off nv1 (D4), no chart Ingress.
      Done when: the render shows a `hubble-ui` Deployment and Service in `kube-system`, not placed on nv1.
- [ ] **1b.3 Route and auth app.** New Kustomize app `cluster/apps/system/hubble-ui/` (use the `add-app` skill),
      `namespace: kube-system`, `plugin.env` `SECRET_PROVIDER: cluster-secrets`, **no** `managedNamespaceMetadata`
      (the cilium app owns that namespace's labels). It is a separate app so the core cilium app does not start
      depending on the secret-replacer plugin. Resources:
  - `HTTPRoute` `hubble-ui`: parent `envoy-internal` (namespace `envoy-gateway`, `sectionName: https`) only,
    hostname `hubble.<secret:private-domain>`, annotation `external-dns.alpha.kubernetes.io/controller: dns-controller`
    (same as the Grafana route), backend Service `hubble-ui` port 80.
  - `ExternalSecret` `hubble-ui-oidc` (`ClusterSecretStore` `bitwarden`, key named by the owner in 1b.1) producing a
    Secret with key `client-secret`.
  - `SecurityPolicy` `hubble-ui` (`gateway.envoyproxy.io/v1alpha1`) targeting the HTTPRoute: `oidc` with issuer
    `https://l.<secret:private-domain>/realms/home` (as in `cluster/apps/core/argocd/patches/argocd-cm.yaml`),
    `clientID: hubble-ui`, `clientSecret` ref to `hubble-ui-oidc`, `redirectURL` and `logoutPath`. Add
    `authorization` with `defaultAction: Deny` and one allow rule on the group claim from 1b.1, if Envoy Gateway
    v1.10 supports claim-based authorization for OIDC sessions (check the v1.10 docs; it may need a `jwt` provider
    reading the ID-token cookie). If it does not, rely on the Keycloak-side restriction and write which one is in
    force into plan.md.

  Done when: `kubectl kustomize cluster/apps/system/hubble-ui` renders the three objects; `task lint:manifests -- hubble-ui`
  is clean; no private domain literal in any file (`grep` for it before committing).

- [ ] **1b.4 PR and merge.** Push and open the PR only on the owner's instruction. Impact statement: "Rolls the cilium
      agent DaemonSet once more (values change), adds hubble-ui in kube-system, a LAN-only route with Keycloak sign-in
      and an AdGuard DNS record. Rollback: revert, then delete hubble-ui objects by hand (cilium prune is off)."
- [ ] **1b.5 Verify (read-only).** `curl -sI https://hubble.<private-domain>/` from the LAN returns a 302 to Keycloak;
      the same host does not resolve through public DNS (no Cloudflare record); the owner signs in and sees flows for
      `kube-system`; if a second Keycloak test user exists, it is refused. Check that the Envoy proxy can reach the
      Keycloak issuer (an OIDC discovery error shows in the envoy-internal proxy logs, loki-log-queries skill).

## Phase 2 (optional): L7 HTTP visibility on LiteLLM

- [ ] **2.1 Policy.** Add `cluster/apps/ai/litellm/templates/ciliumnetworkpolicy-l7.yaml`: a `CiliumNetworkPolicy`
      selecting the litellm pods, ingress on TCP 4000 from exactly the sources in the existing `litellm` NetworkPolicy
      (see `docs/src/k8s/ai-gateway.md` "Network policies"), with `rules: http: [{}]` (allow all HTTP, for visibility).
      Done when: rendered with the litellm app's render command, sources match the NetworkPolicy one for one.
- [ ] **2.2 Merge** (consent; impact: "LiteLLM ingress on 4000 goes through cilium-envoy on its node; a wrong source
      list blocks a client; rollback: revert and delete the CNP by hand").
- [ ] **2.3 Verify.** Owner: `hubble observe -n ai --protocol http --last 50` shows L7 records. Run one long streaming
      completion (over 2 minutes) through the gateway and one Lingarr-sized request; both complete. If streaming breaks,
      revert and record why in plan.md.

## Phase 3: egress policies

Before writing: read `evidence.md` from 1.8. The rules below are a template; the evidence decides the allow list.

- [ ] **3.1 Workspace egress template.** For each workspace namespace, a `CiliumNetworkPolicy` in that app's
      `templates/` (`cluster/apps/ai/agent-workspaces/`, `cluster/apps/system/dev-workspace/`, and the Coder workspace
      pods in `cluster/apps/ai/coder/` if they run in-cluster) selecting the workspace pods, egress only: - kube-dns: `toEndpoints` `k8s:io.kubernetes.pod.namespace: kube-system`, `k8s-app: kube-dns`, UDP/TCP 53, with
      `rules: dns: [{matchPattern: "*"}]` (gives DNS visibility and is needed for any `toFQDNs`) - `toEntities: [kube-apiserver]` only if the workspace RBAC (`templates/rbac.yaml`) is meant to be used from inside - LiteLLM: `toEndpoints` litellm pods in `ai`, TCP 4000 - in-cluster peers seen in evidence (for example agent-to-agent SSH in `agent-workspaces`) - internet: `toCIDRSet: [{cidr: 0.0.0.0/0, except: [10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 100.64.0.0/10, 169.254.0.0/16]}]` - LAN exceptions only if evidence shows a needed one, each with a comment saying why
      Done when: rendered; every evidence destination is either allowed or listed in evidence.md as deliberately blocked.
- [ ] **3.2 Roll out one namespace per PR**, `dev-workspace` first (least used), then `agent-workspaces`, then Coder.
      Impact statement: "Workspace pods in <ns> lose egress to anything not listed, including the LAN; running sessions
      keep working only for allowed destinations. Rollback: revert the PR; if the owning app has `prune: false`, also
      delete the CNP by hand."
- [ ] **3.3 Verify each namespace.** Owner: `hubble observe -n <ns> --verdict DROPPED --since 1h` after normal use;
      from a workspace shell: `curl -sS -m 5 https://github.com` succeeds, `curl -sS -m 5 http://192.168.48.1` and a
      request to an LB IP such as `192.168.48.21:443` fail. Record results in evidence.md.
- [ ] **3.4 LiteLLM egress.** In `cluster/apps/ai/litellm/templates/`, a CNP selecting litellm pods with egress to:
      kube-dns (with the dns rule), its Postgres (`cnpg.io/cluster=litellmdb-cnpg`, 5432), Dragonfly (6379),
      `llama-server` and `llm-embeddings` (8080), kube-apiserver if the operator-managed pod needs it, and
      `toFQDNs` `matchName` entries for exactly the provider domains in evidence.md. Same merge, impact and verify
      pattern (a test completion on each alias: `local`, `local-fast`, `cheap` and one ChatGPT alias).
- [ ] **3.5 Docs.** Replace the "There is no egress policy" sentence in `docs/src/k8s/ai-gateway.md`; add an egress
      row to `docs/src/k8s/dev-workspace.md` and the agent-workspaces doc; state how to add a new allowed destination.

## Phase 4: Tetragon pilot (log-only)

- [ ] **4.1 App.** New app `cluster/apps/system/tetragon/` (use the `add-app` skill): `Chart.yaml` depending on chart
      `tetragon` from `https://helm.cilium.io/` (latest stable, check with `helm search repo cilium/tetragon`),
      namespace `kube-system` or a new `tetragon` namespace with privileged pod security labels like the cilium
      `app-config.yaml`. Values: affinity that excludes nv1 (D4); memory limit set (start 512Mi, adjust from usage);
      `tetragon.exportAllowList` restricted to the workspace namespaces; export to the container's stdout so the
      existing Alloy `k8s-logs` pipeline ships events to Loki (verify the export sidecar's behaviour in the chart);
      ServiceMonitor on. `syncPolicy` as other system apps.
      Done when: renders; `task lint:manifests -- tetragon` clean.
- [ ] **4.2 Policies.** `TracingPolicyNamespaced` objects in each workspace namespace, actions `Post` only (D7):
      process exec (default events), reads of `/var/run/secrets/kubernetes.io/serviceaccount/token`, `ptrace`, `mount`,
      `setns`/`unshare`, writes under `/etc`. Start from the upstream example policies; cite which ones in the file header.
- [ ] **4.3 Gate: sandboxd check.** After merge (consent; impact: "adds a privileged hostPID DaemonSet on mc1-mc3;
      no enforcement; rollback: revert and delete the app"), from a workspace pod run `cat /etc/hostname` and a read of
      its service-account token. In Loki (loki-log-queries skill) confirm both events arrive with correct namespace,
      pod name and a parent process chain. If pod attribution is missing or wrong on all nodes: stop, revert, record
      in plan.md as a finding against Talos workload isolation.
- [ ] **4.4 Usage.** After 7 days record Tetragon memory per node, Loki ingest added (bytes/day for the Tetragon
      stream) and event count per day. Tune the allow list if ingest exceeds what the owner accepts.
- [ ] **4.5 Decision (owner).** After at least 3 weeks: keep log-only, move selected rules to `Sigkill`, or remove
      Tetragon. Record the decision and the data behind it in plan.md.

## Phase 5: close out

- [ ] **5.1** Add a "Cilium" section to `docs/src/general/network.md` (or a new `docs/src/k8s/cilium.md` linked from
      the docs nav): what is enabled, the D8 "not doing" list with reasons, where policies live, how to read flows.
- [ ] **5.2** Update the `cluster-reference` skill in `.agents/skills/` (Hubble relay, Tetragon, egress policy
      locations), run `.agents/bin/sync-skills`, commit both.
- [ ] **5.3** Add a TODO item for native routing (VXLAN → native, `autoDirectNodeRoutes`, BPF masquerade) if the owner
      still wants it evaluated later.
- [ ] **5.4** Archive per "Archive after Ship" in `.plans/README.md`, after extracting knowledge.
