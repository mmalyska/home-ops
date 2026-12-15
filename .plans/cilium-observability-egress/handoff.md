# Handoff: 24-hour export volume reading, task 1.8c2 (2026-12-16)

Plan: [plan.md](plan.md), tasks: [tasks.md](tasks.md), evidence: [evidence.md](evidence.md). Written 2026-12-15 for the
session that takes the reading on or after **2026-12-16 15:31 UTC** (24 h after the #6728 filter took effect). Read
`AGENTS.md` and the three files first.

## Transfer state

```yaml
task: cilium-observability-egress / 1.8c2 (verify), then wait for 1.8d
from: Claude Code session, 2026-12-15
to: unassigned
base_sha: 1d591b15 # main after #6728
branch: none # create one from origin/main for the evidence commit
worktree: none
profile: standard
topology: solo
status: waiting # on time: the reading needs 24 h of data
```

## Completed changes

All merged to `main` on 2026-12-15; no open branch belongs to this plan.

- #6725: CNP `dns-visibility` in `dev-workspace`, `agent-workspaces` and `ai` (LiteLLM pods), `enableDefaultDeny.egress:
false`, so DNS goes through the Cilium DNS proxy and nothing is blocked.
- #6726: Hubble dynamic exporter on (`cluster/apps/core/cilium/values.yaml`), flow log `egress-survey` writing to the
  cilium-agent stdout until `2026-12-30T00:00:00Z`; Alloy `k8s-logs` ships it to Loki.
- #6728: the flow log keeps only policy verdicts (event type 5), egress, from the surveyed pods, without lookups to
  CoreDNS: one line per new connection with `destination_names`.
- #6727: Alloy `k8s-logs` tolerates `nvidia.com/gpu`, runs 4/4 including nv1.

Live checks and the first volume reading (about 15 MB a day from an 89-second window during an active session) are in
`evidence.md`, "Task 1.8 live check".

## Exact next step: the 24-hour reading (read-only)

Loki and Prometheus are reachable by service name from the dev workspace; no port-forward. Use a fixed end time so
the window is exactly the 24 h after the filter (`end` = 2026-12-16T15:31:05Z) or the last 24 h if later.

```sh
L=http://loki.monitoring.svc:3100
P=http://prometheus-stack-kube-prom-prometheus.monitoring.svc:9090
T=$(date -d '2026-12-16T15:31:05Z' +%s)   # or $(date +%s) for the last 24 h
S='{namespace="kube-system", container="cilium-agent"} |= `"flow":`'
lq() { curl -s --get "$L/loki/api/v1/query" --data-urlencode "query=$1" --data-urlencode "time=$T" \
  | jq -r '.data.result[] | "\(.metric|tostring) \(.value[1])"'; }

lq "sum by (node_name) (bytes_over_time($S | json node_name=\"node_name\" [24h]))"   # bytes per node
lq "sum(count_over_time($S [24h]))"                                                  # lines
lq "sum(count_over_time($S |= \`trace_observation_point\` [24h]))"                   # must be empty or 0
lq "sum by (src) (count_over_time($S | json src=\"flow.source.namespace\" [24h]))"   # lines per namespace
curl -s --get "$P/api/v1/query" --data-urlencode 'query=sum(increase(loki_distributor_bytes_received_total[24h]))/2^20' \
  --data-urlencode "time=$T" | jq -r '.data.result[].value[1]'                      # all Loki ingest, MiB
```

If a 24 h range query is refused or times out, split it into four 6 h windows (loki-log-queries skill). Also check that
the agents logged no `Failed to parse dynamic exporter config` and are still at the 2026-12-15 restart count
(`kubectl -n kube-system get pods -l k8s-app=cilium`).

Expected: tens of MB a day at most, a few percent of Loki's ingest (about 985 MiB a day before the export), no trace
events, lines from `dev-workspace`, `agent-workspaces` and `ai`.

## After the reading

1. Add a row "Volume, 24 h" to `evidence.md` "Task 1.8 live check" (bytes per node, lines, share of Loki ingest).
2. Tick 1.8c2 in `tasks.md` with the number, add a Progress line to `plan.md`, and archive or mark this handoff
   superseded.
3. Put the number to the owner. If it is more than the owner accepts, the lever is the flow log's filters or its
   `end` in `values.yaml` (ConfigMap only, no agent restart; consent at merge, impact "ConfigMap only").
4. Commit in a linked worktree; push and open the PR only on the owner's instruction.

Then the plan waits for `end` (2026-12-30T00:00Z) and task 1.8d (summary of destinations from Loki, written to
`evidence.md`), then phase 3.

## Tests and results

| Check                       | Command / method                          | Revision / date      | Result  | Evidence / reason                     |
| --------------------------- | ----------------------------------------- | -------------------- | ------- | ------------------------------------- |
| Exporter reload, no restart | agent logs, pod ages                      | 1d591b15, 2026-12-15 | PASS    | evidence.md, "Task 1.8 live check"    |
| No trace events after #6728 | Loki count with `trace_observation_point` | 1d591b15, 2026-12-15 | PASS    | 0 in the first 89 s                   |
| 24-hour volume              | Loki `bytes_over_time` over 24 h          | none                 | NOT RUN | needs data until 2026-12-16 15:31 UTC |

## Risks and permissions

- The first reading came from an active session in the dev workspace; a quiet day may read lower, a busy agent day
  higher. If the 24 h number looks off, compare per namespace.
- The agent log also carries the export: `kubectl logs` of a cilium agent shows flow lines among the agent's own
  messages; filter with `grep -v '"flow":'`.
- Authority: the owner's instruction in the resuming session; this file grants nothing. Read-only checks need no
  consent. Every merge deploys (GITOPS_TRIGGER) and needs fresh consent; push and PR only on instruction.
- No secret reads. Never write the private domain into evidence: write `<private-domain>`.
