# Handoff: resume at task 1.8 (2026-12-07)

> Superseded on 2026-12-15: the owner chose option 3 (flow export). Current state is in plan.md "Progress" and
> tasks.md 1.8a-1.8d. Kept as history.

Plan: [plan.md](plan.md), tasks: [tasks.md](tasks.md), evidence: [evidence.md](evidence.md). Written 2026-12-01 for
the session that picks the plan up on or after 2026-12-07. Read all three files and `AGENTS.md` first.

## Transfer state

```yaml
task: cilium-observability-egress / 1.8
from: Claude Code session, 2026-12-01
to: unassigned
base_sha: 61fce62aab4a9c40d2a17f1fcdc74c9534ccd52e # main when this handoff was written
branch: none # create one from origin/main when evidence is ready to commit
worktree: none
profile: standard
topology: solo
status: planned
```

## Completed changes and affected files

All merged to `main`; no open branch, worktree or uncommitted change belongs to this plan.

- Phase 1, 1b, 1c (#6521 to #6530): Cilium and Hubble metrics, ServiceMonitors, dashboards, Hubble relay, Hubble UI
  behind Keycloak, Hubble TLS from cert-manager. Task 1.10: VLAN block on switch ports.
- #6537: `envoy.httpRetryCount: 0` in `cluster/apps/core/cilium/values.yaml`; the agents were restarted by hand.
- Phase 2 (LiteLLM L7 visibility): added in #6538, removed in #6540, CiliumNetworkPolicy deleted by hand (the app has
  `prune: false`). No CiliumNetworkPolicy exists in the cluster.
- Task 1.11 (#6541, live result #6542): cilium-envoy metrics kept to `envoy_server_*` and `envoy_cilium_*`, 261 series
  (was 8,211); all four targets up.
- Docs: "L7 proxy" and "Cilium observability" in `docs/src/general/network.md`, "Network policies" in
  `docs/src/k8s/ai-gateway.md`.

## Decisions and context

- Phase 2 was dropped on 2026-12-01 (D9). Cilium's ingress proxy hides client addresses (the pod sees the node's
  CiliumInternalIP, no original source, no X-Forwarded-For), and the per-request view duplicates LiteLLM's own metrics.
  `httpRetryCount: 0` stays, so any future `http` rule does not resend paid model calls.
- Task 1.8 cannot run as written. It assumes 7 days of Hubble history, but the relay buffer holds 16,380 flows at about
  400 flows/s: `hubble observe` reaches back about one minute (seen 2026-12-01). The 7 days of Hubble metrics carry
  namespace context only (D2) and no DNS query names: they show which namespaces talk, not to which domains or IPs.
- Options to put to the owner before collecting:
  1. Record `hubble observe -n <ns> --follow -o jsonpb`, plus `--protocol dns`, per namespace (`agent-workspaces`,
     `dev-workspace`, `ai`) for several hours of normal use, then summarise. No cluster change;
     covers only the recorded window.
  2. Widen Hubble metrics for a few days (destination context, DNS `query` label), then revert. Each change is a
     Cilium values change: ConfigMap only, agents restarted by hand (`rollOutCiliumPods: false`), consent per step.
  3. Hubble flow export to a file or Loki. The chart has no stdout option (task 1.1), so this needs more work.
- Recommendation: option 1, cross-checked against 7 days of `hubble_flows_processed_total` and `hubble_drop_total` by
  namespace from Prometheus. The owner has not chosen yet.

## Tests and results

| Check                         | Command / method                          | Revision / host / date | Result  | Evidence / reason                      |
| ----------------------------- | ----------------------------------------- | ---------------------- | ------- | -------------------------------------- |
| Real client IPs after cleanup | `hubble observe` to litellm pods          | main, 2026-12-01       | PASS    | evidence.md, "Phase 2 live check"      |
| cilium-envoy series count     | Prometheus `count by (job)` on `envoy_.*` | main, 2026-12-01       | PASS    | evidence.md, "Task 1.11 live check"    |
| Task 1.8 destination list     | not started                               | none                   | NOT RUN | waits for the owner's choice of option |

## Risks and missing permissions

- Risks: option 1 misses traffic outside the recorded window (nightly jobs, rare updates); phase 3 rules written from
  it need a log-only or audit period before enforcement.
- Authority source: the owner's instruction in the session that resumes; this file grants nothing.
- Actor authorization: none assigned. SOLO.
- Delivery authority: none. Commit in a linked worktree is allowed; push and PR only on the owner's instruction.
- Runtime impact and fresh consent: NOT AUTHORIZED. Port-forwards and live reads were allowed in the 2026-12-01 session
  only; ask again. Every merge deploys (GITOPS_TRIGGER) and needs fresh consent with the impact statement from
  tasks.md. Manual kubectl changes (restarts, deletes) need consent per action.
- Missing permissions: no secret reads, LiteLLM virtual keys included; the owner runs key-based requests.

## Exact next step

Put the three options for task 1.8 to the owner and get a choice. With option 1 and consent for port-forwards, start
`kubectl -n kube-system port-forward svc/hubble-relay 4245:80` in the background and record per namespace with
`hubble --server localhost:4245 observe -n <ns> --follow -o jsonpb` into the session scratchpad. Expected result: a
list of distinct destinations (namespace, identity, port) and DNS names per namespace, summarised into evidence.md.

Remaining tasks: 1.8, then phase 3 (egress CiliumNetworkPolicies, written from the 1.8 evidence), phase 4 (Tetragon
log-only pilot), phase 5 (docs, skill, archive). Rollback: none needed for option 1; option 2 reverts the values change.

How-to notes from 2026-12-01:

- The `hubble` CLI v1.20.4 is in `~/.local/bin`. Prometheus is `svc/prometheus-stack-kube-prom-prometheus` port 9090
  in `monitoring`. Stop port-forwards when done.
- jq on hubble jsonpb: guard pod names, `((.flow.destination.pod_name // "") | startswith("x"))`; without the
  parentheses `//` binds wrongly.
- A port-forward to a pod bypasses its policies and any proxy; test real paths through the gateway or from a pod.
- Kubelet probes arrive from the host identity.

## Receiver preflight

1. Read `AGENTS.md`, plan.md and tasks.md; confirm the owner wants 1.8 resumed and which option.
2. Before any write, create a linked worktree from origin/main and run `.agents/bin/worktree-preflight`.
3. Treat the results above as history; re-check live state before relying on it.
