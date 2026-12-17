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
- [x] **1.6 PR.** (Done: #6522, merged 2026-11-30.) Commit on the branch; push and open the PR only on the owner's instruction.
      Impact statement for the merge: "Rolls the cilium agent DaemonSet and operator on all four nodes (brief per-node
      agent restart, pod traffic continues); adds hubble-relay, ServiceMonitors and dashboards. Rollback: revert;
      relay and ServiceMonitors then need manual deletion (prune is off)."
- [x] **1.7 Live verification (after merge, read-only).** (Done 2026-11-30, results in `evidence.md`; the relay needed the CA
      replacement recorded in plan.md "Progress". Owner's `hubble observe` run summarised in `evidence.md`.) `kubectl -n kube-system get pods -l k8s-app=hubble-relay -o wide`
      (Running, not on nv1); Prometheus targets for cilium-agent, cilium-operator, cilium-envoy and hubble are up
      (prometheus-historical-queries skill); Grafana shows the Cilium and Hubble dashboards; count new series with
      `count({__name__=~"hubble_.*"})` and `count({__name__=~"cilium_.*"})` and record the numbers here.
      Until phase 1b is live, the owner, in the elevated session: `cilium hubble port-forward` then `hubble observe --verdict DROPPED --last 100`
      and `hubble observe -n agent-workspaces --last 100`; paste the output summary as evidence.
- [ ] **1.8 Egress survey (flow export, D11 and D12).** The first version of this task assumed 7 days of Hubble
      history; the relay keeps about 30 s (plan.md "Progress", 2026-12-15).

  - [x] **1.8a Design and changes.** (Done 2026-12-15 on `feat/cilium-flow-export` and `feat/cilium-dns-visibility`.)
  - [x] **1.8b Merge the DNS-visibility policies first** (consent). (Done: #6725 merged 2026-12-15; checks in plan.md
        "Progress"; the LiteLLM check was its log and exported egress, not a test request.) Impact: "Adds CNP `dns-visibility` in
        `dev-workspace`, `agent-workspaces` and `ai` (litellm pods): their DNS to kube-dns goes through the Cilium DNS
        proxy; no egress is blocked (`enableDefaultDeny.egress: false`); no pod restarts. During a later agent
        restart, DNS from these pods on that node can fail for a few seconds. Rollback: revert, then delete the three
        CNPs by hand (all three apps have `prune: false`)." Verify: `kubectl get cnp -A` shows the three as Valid;
        `hubble observe -n dev-workspace --protocol dns --last 20` shows query names; a workspace shell still resolves
        and reaches `github.com`; LiteLLM answers a test request (owner).
  - [x] **1.8c Merge the flow export** (consent). (Done: #6726 merged 2026-12-15; about 1.9 GB a day, so 1.8c2.) Impact: "Rolls the cilium agent DaemonSet on all four nodes (brief
        per-node agent restart; pod traffic continues; with 1.8b live, DNS from the surveyed pods on that node can fail
        for a few seconds); adds ConfigMap `cilium-flowlog-config`; egress flows of the surveyed pods are written to
        the cilium-agent log and shipped to Loki until 2026-12-30T00:00Z. Rollback: revert (rolls the agents again);
        the ConfigMap then needs deleting by hand (prune is off)." If the merge is later than 2026-12-16, move `end`
        so the window stays 14 days. Verify: the agent logs show no `Failed to parse dynamic exporter config`; in
        Loki, `{namespace="kube-system", container="cilium-agent"} |= `"flow":`` returns flows from the three
        namespaces with DNS names; measure bytes per day for that stream after 24 h and stop early (set `end` to
        now) if it is more than the owner accepts.
  - [x] **1.8c2 Policy verdicts only** (consent at merge). (Done: #6728 merged 2026-12-15; 24-hour reading
        2026-12-17: 8.3 MiB and 13,843 lines a day, all `L3_L4`, no trace events, about 1.4 % of Loki ingest; `evidence.md`.) Impact: "ConfigMap `cilium-flowlog-config` only; the
        agents re-read it, no restart; the export keeps one record per new connection. Rollback: revert." Verify:
        flow lines in Loki all have `Type` `L3_L4` without `trace_observation_point`; bytes per day for the stream
        after 24 h.
  - [ ] **1.8d Summarise** after `end`: per namespace, distinct destinations (namespace or identity, port) and DNS
        names, from Loki (loki-log-queries skill; split queries by day). Record the summary in `evidence.md` (names
        and ports only, never the private domain: write `<private-domain>` instead), and list LAN destinations
        separately, since D5 blocks the LAN by default.

- [x] **1.9 Orphaned Job (consent).** (Done 2026-11-30 with the owner's consent; the cilium app is Synced and Healthy.) The cilium app shows OutOfSync because `Job/hubble-generate-certs-77a6ab45b1`
      (from before #6522) is no longer rendered and the app has `prune: false`. With the owner's consent for this
      action, delete it; nothing else references it:

  ```sh consent-gated
  kubectl -n kube-system delete job hubble-generate-certs-77a6ab45b1
  ```

  Done when: the cilium app is Synced and Healthy.

- [x] **1.10 VLAN drops (owner, switch change).** (Done 2026-11-30: "Block All" on USW Flex 2.5G 8 ports 1-4; drops at zero
      on all nodes, results in `evidence.md`.) Cause found (see `evidence.md`): the node switch ports pass every
      VLAN tagged, though the nodes use only VLAN 48 untagged. In UniFi, set the port profile of the ports for mc1, mc2,
      mc3 and nv1 to native VLAN 48 with tagged VLAN management "Block All". Do one node first and confirm it keeps
      its address, the Multus pods on it keep `net1` connectivity, and `hubble_drop_total{reason="VLAN_FILTERED"}`
      for that node drops to zero; then the rest. No cluster change. Benefit: less noise, and a node can no longer
      reach other VLANs at layer 2 through a VLAN sub-interface.
- [x] **1.11 Envoy metric volume (optional).** (Done on `chore/cilium-envoy-metric-trim`, PR #6541: no Cilium dashboard and no
      rule in the repo uses an `envoy_*` metric, so the keep rule is `envoy_(server|cilium)_.+`, 278 of 8,211 live
      series; series count after merge in `evidence.md`.) `cilium-envoy` adds about 7.9k series (of about 17.4k new) while no L7
      rule uses Envoy (phase 2 was dropped on 2026-12-01). Add `envoy.prometheus.serviceMonitor.metricRelabelings`
      that keep only the series the Cilium dashboards use, render, and compare the series count after merge (consent
      at merge; impact: cilium-envoy ServiceMonitor change only, no pod restart).

## Phase 1c: Hubble TLS from cert-manager (own PR, independent of 1b to 3)

Decision D10. The CA replaced on 2026-11-30 is valid until about 2029-11-30, so this is not urgent, but it should land
before phase 4 so the cluster does not depend on someone remembering the date.

- [x] **1c.1 Design check.** (Done: answers in plan.md "Phase 1c design".) Read the Cilium 1.20 docs and chart for `hubble.tls.auto.method: certmanager` and
      `hubble.tls.auto.certManagerIssuerRef`, and the `cluster/apps/system/cert-manager/` app (it has Let's Encrypt
      `ClusterIssuer`s only). Answer in plan.md before writing code:
  - CA source: a self-signed `ClusterIssuer` that issues a CA `Certificate` (suggest 10 years, `renewBefore` 1 year)
    into a Secret in `kube-system`, plus a CA `Issuer` in `kube-system` that signs the Hubble leaves. Where these
    live (the cilium app, which then needs the cert-manager CRDs, or the cert-manager app).
  - CA renewal: when cert-manager renews the CA, existing leaves still carry the old `ca.crt` until each is renewed,
    and the relay and agents can briefly distrust each other. Decide: long CA life plus a documented re-issue step,
    or trust-manager. Record the choice.
  - Bootstrap: `provision/talos/apps/helmfile.yaml` installs cilium from the same `values.yaml` before cert-manager
    exists, so `Certificate` objects would fail there. The helmfile release needs an override (for example
    `hubble.tls.auto.method: cronJob` or Hubble TLS off during bootstrap); confirm what the chart renders in each case.
  - Migration: the chart stops rendering the `hubble-generate-certs` CronJob and Job; with `prune: false` they must be
    deleted by hand afterwards (consent). The `ignoreDifferences` entries in `cluster/apps/core/cilium/app-config.yaml`
    for `hubble-server-certs`, `hubble-relay-client-certs`, `hubble-ca-cert` and `cilium-ca` may no longer be needed.
- [x] **1c.2 Change.** (Done on `feat/cilium-hubble-certmanager`, on top of the bootstrap helmfile fix
      `fix/bootstrap-helmfile-values`: that fix was needed first, see plan.md "Progress".) Values, issuer objects, helmfile override and `app-config.yaml` cleanup as decided in 1c.1.
      Done when: `helm template` of the cilium app renders `Certificate` objects for the server and relay client
      certificates and no `certgen` CronJob; the helmfile render (bootstrap path) still succeeds without cert-manager
      CRDs; `task lint:manifests -- cilium` and `task lint:manifests -- cert-manager` are clean.
- [x] **1c.3 Alert.** (Done: `prometheusrule-certificates.yaml`, 5 promtool tests, cert-manager ServiceMonitor.) Add a `PrometheusRule` in `cluster/apps/system/prometheus-stack/templates/` that fires when any
      cert-manager certificate expires within 30 days (`certmanager_certificate_expiration_timestamp_seconds - time()`)
      or is not Ready (`certmanager_certificate_ready_status{condition="False"}`) for an hour. Check first that
      cert-manager metrics are scraped. Add a promtool rule test if the app has them.
- [x] **1c.4 PR and merge.** (Done: #6526 merged 2026-11-30, after #6525.) Push and open the PR only on the owner's instruction. Impact statement: "Hubble TLS
      certificates are re-issued by cert-manager from a new CA; the relay may lose its agent connections for up to a
      few minutes until both sides have the new certificates; pod networking and metrics are unaffected. Rollback:
      revert; the certgen Job then issues certificates again (delete the cert-manager-made Secrets first, consent)."
- [x] **1c.5 Verify (read-only), then clean up (consent).** (Done 2026-11-30, see `evidence.md`; the owner ran the
      cleanup.) `kubectl -n kube-system get certificate` all Ready;
      `hubble-server-certs` and `hubble-relay-client-certs` carry cert-manager annotations; relay log shows `Connected`
      to all four agents; Prometheus has `certmanager_*` series and the `certificate-alerts` rules are loaded. Then,
      with the owner's consent, delete the `certgen` leftovers (the app has `prune: false`):

  ```sh consent-gated
  kubectl -n kube-system delete cronjob,job -l k8s-app=hubble-generate-certs
  kubectl -n kube-system delete serviceaccount,role,rolebinding hubble-generate-certs
  kubectl -n kube-system delete secret cilium-ca
  ```

- [x] **1c.6 Docs.** (Done: `docs/src/general/network.md` "Hubble TLS", `docs/src/k8s/bootstrap.md` "Hubble TLS after bootstrap".) Update the "Hubble TLS" paragraph in `docs/src/general/network.md` to the cert-manager setup.

## Phase 1b: Hubble UI behind Keycloak (separate PR, after phase 1 is live)

Decision D3: the UI is reachable on `envoy-internal` only and every request passes Keycloak sign-in through an Envoy
Gateway `SecurityPolicy` (OIDC). Hubble UI has no login of its own and shows flows for every namespace.

- [x] **1b.1 Keycloak client (owner, manual).** (Done 2026-11-30: client `hubble-ui`, secret in Bitwarden; the owner
      chose the group gate; in Keycloak `hubble-admins` is a client role of `hubble-ui`, so the rule checks
      `resource_access.hubble-ui.roles`: the first rule checked `groups` and denied the owner, fixed on
      `fix/hubble-ui-client-role`.) In realm `home`, create a confidential OIDC client `hubble-ui` with
      redirect URI `https://hubble.<private-domain>/oauth2/callback` (the Envoy Gateway default callback path; confirm
      it in 1b.3) and a logout redirect back to the same host. Limit access to the owner: add a client role or group
      (for example `hubble-admins`) and a `groups` claim mapper, so 1b.3 can authorize on it. Store the client secret as
      a new Bitwarden Secrets Manager entry and tell the agent only its key name.
      Done when: the owner confirms the client exists and names the Bitwarden key.
- [x] **1b.2 Chart values.** (Done on `feat/hubble-ui`.) In `cluster/apps/core/cilium/values.yaml`: `hubble.ui.enabled: true`, requests for
      frontend and backend (start `cpu: 10m`, `memory: 64Mi` each), affinity off nv1 (D4), no chart Ingress.
      Done when: the render shows a `hubble-ui` Deployment and Service in `kube-system`, not placed on nv1.
- [x] **1b.3 Route and auth app.** (Done on `feat/hubble-ui`. Claim check: the OIDC filter forwards the access
      token (`forwardAccessToken`) and a `jwt` provider validates it from the `Authorization` header, so no ID-token
      cookie is read; `refreshToken: true` renews the 5-minute Keycloak tokens. The owner confirmed the UUID goes in
      the ExternalSecret like the other manifests.) New Kustomize app `cluster/apps/system/hubble-ui/` (use the `add-app` skill),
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

- [x] **1b.4 PR and merge.** (Done: #6528 and the fix #6529, merged 2026-11-30.) Push and open the PR only on the owner's instruction. Impact statement: "Rolls the cilium
      agent DaemonSet once more (values change), adds hubble-ui in kube-system, a LAN-only route with Keycloak sign-in
      and an AdGuard DNS record. Rollback: revert, then delete hubble-ui objects by hand (cilium prune is off)."
- [x] **1b.5 Verify (read-only).** (Done 2026-11-30, see `evidence.md`.) `curl -sI https://hubble.<private-domain>/` from the LAN returns a 302 to Keycloak;
      the same host does not resolve through public DNS (no Cloudflare record); the owner signs in and sees flows for
      `kube-system`; if a second Keycloak test user exists, it is refused. Check that the Envoy proxy can reach the
      Keycloak issuer (an OIDC discovery error shows in the envoy-internal proxy logs, loki-log-queries skill).

## Phase 2 (optional): L7 HTTP visibility on LiteLLM — dropped 2026-12-01

Live from #6538 (10:46 UTC) until its removal (#6540), then dropped by the owner; reasons in plan.md "Progress",
checks in `evidence.md`. Task 2.0 (`httpRetryCount: 0`) stays: it does nothing without `http` rules and is the safer
default if one is added later.

- [x] **2.0 No proxy retries (before 2.2).** (Done 2026-12-01: #6537 merged, agents restarted with the owner's
      consent, all four log `http-retry-count='0'`. PR #6537 on `fix/cilium-envoy-no-http-retry`: `envoy.httpRetryCount: 0`
      and an "L7 proxy" paragraph in `docs/src/general/network.md`.) The proxy retries any 5xx up to 3 times; the
      owner chose 0 on 2026-12-01 so failed model requests are not resent. Merge (consent; impact: "`cilium-config`
      ConfigMap only, no pod restart, no traffic change; rollback: revert"), then with separate consent restart the
      agents, which read the setting only at start:

  ```sh consent-gated
  kubectl -n kube-system rollout restart ds/cilium
  ```

  Done when: every agent runs with `http-retry-count` 0 (`kubectl -n kube-system exec ds/cilium -- cilium-dbg config -a`
  in the elevated session, or the agent start-up log), checked on all four nodes. Only then merge 2.2.

- [x] **2.1 Policy.** (Done on `feat/litellm-l7-visibility`, PR #6538: CNP `litellm-l7-visibility`, two ingress rules matching
      the NetworkPolicy's two; the proxy defaults it brings are in plan.md "Progress".) Add `cluster/apps/ai/litellm/templates/ciliumnetworkpolicy-l7.yaml`: a `CiliumNetworkPolicy`
      selecting the litellm pods, ingress on TCP 4000 from exactly the sources in the existing `litellm` NetworkPolicy
      (see `docs/src/k8s/ai-gateway.md` "Network policies"), with `rules: http: [{}]` (allow all HTTP, for visibility).
      Done when: rendered with the litellm app's render command, sources match the NetworkPolicy one for one.
- [x] **2.2 Merge** (done: #6538 merged 2026-12-01; after 2.0 is done; consent; impact: "LiteLLM ingress on 4000 goes through cilium-envoy on its node; a wrong source
      list blocks a client; rollback: revert and delete the CNP by hand").
- [x] **2.3 Verify.** (Done in part 2026-12-01, see `evidence.md`: L7 records, gateway path and real client traffic
      passed; the long streaming and Lingarr-sized requests were not run before the phase was dropped.) Owner: `hubble observe -n ai --protocol http --last 50` shows L7 records. Run one long streaming
      completion (over 2 minutes) through the gateway and one Lingarr-sized request; both complete. If streaming breaks,
      revert and record why in plan.md.
- [x] **2.4 Remove (consent).** (Done 2026-12-01: #6540 merged; the owner approved the delete; `kubectl -n ai get cnp`
      empty, Cilium removed the listener on mc3, litellm Synced, LiteLLM logs the gateway pod's address again.) Merge the removal PR (impact: "the CNP is no longer rendered; the litellm app has
      `prune: false`, so traffic keeps going through cilium-envoy until the CNP is deleted; rollback: revert"), then
      with separate consent delete the live object:

  ```sh consent-gated
  kubectl -n ai delete ciliumnetworkpolicy litellm-l7-visibility
  ```

  Done when: `kubectl -n ai get cnp` is empty, the litellm app is Synced, and LiteLLM's log shows client pod addresses
  again (for example Hermes and Honcho) instead of the node's `CiliumInternalIP`.

## Phase 3: egress policies

Before writing: read `evidence.md` from 1.8. The rules below are a template; the evidence decides the allow list.

- [ ] **3.1 Workspace egress template.** For each workspace namespace, a `CiliumNetworkPolicy` in that app's
      `templates/` (`cluster/apps/ai/agent-workspaces/` and `cluster/apps/system/dev-workspace/`; both from `charts/workspace`) selecting the workspace pods
      (`app.kubernetes.io/name`: `agent-workspace` or `dev-workspace`; checked live 2026-12-14), egress only:

  - kube-dns: `toEndpoints` `k8s:io.kubernetes.pod.namespace: kube-system`, `k8s-app: kube-dns`, UDP/TCP 53, with
    `rules: dns: [{matchPattern: "*"}]` (gives DNS visibility and is needed for any `toFQDNs`)
  - `toEntities: [kube-apiserver]` only if the workspace RBAC (`templates/rbac.yaml`) is meant to be used from inside
  - LiteLLM: `toEndpoints` litellm pods in `ai`, TCP 4000
  - in-cluster peers seen in evidence (for example agent-to-agent SSH in `agent-workspaces`)
  - internet: `toCIDRSet` with `cidr: 0.0.0.0/0` and `except` 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16,
    100.64.0.0/10 and 169.254.0.0/16
  - LAN exceptions only if evidence shows a needed one, each with a comment saying why

  Done when: rendered; every evidence destination is either allowed or listed in evidence.md as deliberately blocked.

- [ ] **3.2 Roll out one namespace per PR**, `dev-workspace` first (least used), then `agent-workspaces`.
      Impact statement: "Workspace pods in `<ns>` lose egress to anything not listed, including the LAN; running sessions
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
