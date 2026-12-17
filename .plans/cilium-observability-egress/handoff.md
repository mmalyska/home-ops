# Handoff: egress survey summary, task 1.8d (on or after 2026-12-30)

Plan: [plan.md](plan.md), tasks: [tasks.md](tasks.md), evidence: [evidence.md](evidence.md). Written 2026-12-17 for the
session that summarises the survey after its `end`, **2026-12-30T00:00:00Z**. Read `AGENTS.md` and the three files
first. This replaces the 2026-12-15 handoff for task 1.8c2, which is done (`evidence.md`, "Volume, 24 h").

## Transfer state

```yaml
task: cilium-observability-egress / 1.8d (summarise), then phase 3
from: Claude Code session, 2026-12-17
to: unassigned
base_sha: 54608ac4 # main when this handoff was written
branch: none # create one from origin/main for the evidence commit
worktree: none
profile: standard
topology: solo
status: waiting # on time: the survey writes until 2026-12-30T00:00Z
```

## Completed changes

All merged to `main`; no open branch belongs to this plan once the PR carrying this file is merged.

- #6725 (DNS-visibility CNPs), #6726 (Hubble flow log `egress-survey`), #6727 (Alloy on nv1), #6728 (policy verdicts
  only), all 2026-12-15. Details in this plan's `plan.md` "Progress".
- 1.8c2 reading (2026-12-17): 8.3 MiB and 13,843 lines in the first 24 h, all `L3_L4`, about 1.4 % of Loki ingest. The
  owner was given the number; nothing changes unless they ask to stop early.

## Exact next step: the summary (read-only)

Loki keeps about 30 days, so the survey (2026-12-15 15:31 to 2026-12-30 00:00 UTC) can be read until about
2027-01-14. Query by day: a range over more than a day or two may time out (loki-log-queries skill).

```sh
L=http://loki.monitoring.svc:3100
S='{namespace="kube-system", container="cilium-agent"} |= `"flow":`'
J='| json ns="flow.source.namespace", dns="flow.destination_names", dip="flow.IP.destination", dns_ns="flow.destination.namespace", dpod="flow.destination.pod_name", port="flow.l4.TCP.destination_port", uport="flow.l4.UDP.destination_port", verdict="flow.verdict"'
for d in $(seq 0 14); do
  T=$(date -d "2026-12-16T00:00:00Z + $d day" +%s)
  curl -s --get "$L/loki/api/v1/query" --data-urlencode "time=$T" \
    --data-urlencode "query=sum by (ns, dns, dip, dns_ns, dpod, port, uport, verdict) (count_over_time($S $J [24h]))" \
    | jq -c '.data.result[] | .metric + {n: .value[1]}'
done > "$SCRATCH/survey.jsonl"   # any scratch directory of the session
```

The field names were checked on a live line on 2026-12-17 (`flow.IP.destination`, `flow.l4.TCP.destination_port`,
`flow.destination_names`, which is an array and comes back as a string). Then merge the days with `jq` and group per
source namespace:

- in-cluster destinations: namespace and pod (or workload), port
- internet: DNS name (or the IP when there is none), port
- LAN (192.168.0.0/16 and other private ranges outside the pod and service CIDRs): listed separately, since D5 blocks
  the LAN by default and phase 3 needs a reason for every exception

Write the summary into `evidence.md` under a new "Task 1.8d egress survey" heading: names and ports only, never the
private domain (write `<private-domain>`), no IP of a public service that identifies the owner.

## After the summary

1. Tick 1.8d and 1.8 in `tasks.md`; add a Progress line to `plan.md`; archive or mark this handoff superseded.
2. Optional clean-up, after `end` the flow log writes nothing: remove the `egress-survey` flow log from
   `cluster/apps/core/cilium/values.yaml` (ConfigMap only, no agent restart; consent at merge). Keep the
   `dns-visibility` CNPs until phase 3 replaces them.
3. Start phase 3 (task 3.1) from the evidence.
4. Commit in a linked worktree; push and open the PR only on the owner's instruction.

## Tests and results

| Check                       | Command / method                          | Revision / date      | Result  | Evidence / reason                      |
| --------------------------- | ----------------------------------------- | -------------------- | ------- | -------------------------------------- |
| No trace events after #6728 | Loki count with `trace_observation_point` | 54608ac4, 2026-12-17 | PASS    | 0 in the first 24 h                    |
| 24-hour volume              | Loki `bytes_over_time` over 24 h          | 54608ac4, 2026-12-17 | PASS    | 8.3 MiB, about 1.4 % of Loki ingest    |
| Agents stable               | restart count, parse-error log search     | 54608ac4, 2026-12-17 | PASS    | 0 restarts since 2026-12-15 15:23      |
| Survey summary              | per-day Loki queries                      | none                 | NOT RUN | needs data until 2026-12-30T00:00Z     |

## Risks and permissions

- The survey covers two weeks over the holidays; a destination used monthly or rarely may be missing. Phase 3 rolls out
  one namespace at a time with a revert ready, and `hubble observe --verdict DROPPED` after each.
- `destination_names` is empty for a connection made without a DNS lookup through the proxy (hard-coded IPs, or a
  lookup cached before #6725). Group those by IP and look the IP up.
- Authority: the owner's instruction in the resuming session; this file grants nothing. Read-only checks need no
  consent. Every merge deploys (GITOPS_TRIGGER) and needs fresh consent; push and PR only on instruction.
- No secret reads. Never write the private domain into evidence: write `<private-domain>`.
