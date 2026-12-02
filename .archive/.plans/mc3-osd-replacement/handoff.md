# Handoff: replace the Ceph OSD disk on mc3

Snapshot for a new session that resumes this work without the chat that produced it. Read [plan.md](plan.md) and [tasks.md](tasks.md) first;
this file only records state. It grants no permission: every cluster change still needs the owner's consent in the new session.

## Transfer state

```yaml
task: mc3-osd-replacement
from: Claude Code session, 2026-11-30 to 2026-12-01
to: unassigned (the owner's next Claude Code session, from 2026-12-02)
base_sha: b3bb57f1629d2b30d77539bb4475129e35cc8941 # plan base; the branch was cut from origin/main 2c33f42e
branch: fix/ceph-osd-pm883
worktree: /workspaces/home-ops/.worktrees/fix/ceph-osd-pm883
profile: STANDARD
topology: SOLO
status: in_progress
```

`origin/main` had moved to `61fce62a` on 2026-12-01; the branch does not need a rebase for tasks 4 to 7 (they change no files). Rebase before
the merge in task 8 if GitHub reports a conflict.

## Completed changes and affected files

All committed and pushed to `fix/ceph-osd-pm883`, PR **#6550**, open as a **draft with the `do-not-merge` label**. Nothing staged or untracked.

| Commit     | Change                                                                                                                                     |
| ---------- | ------------------------------------------------------------------------------------------------------------------------------------------ |
| `2d9787ac` | `cluster/apps/core/rook-ceph/cluster/values.yaml`: `devicePathFilter: /dev/disk/by-id/ata-(CT500MX500SSD1\|SAMSUNG_MZ7LH960HAJR-00005)_.*` |
|            | `cluster/apps/system/prometheus-stack/templates/prometheusrule-smart.yaml`: `SATAWearHigh` reads attribute 202 or 177 (normalized value)   |
|            | `cluster/apps/system/prometheus-stack/tests/smart.promtool.yaml`: new, three tests (MX500, PM883, raw 177 ignored)                         |
| `9952303f` | `.plans/mc3-osd-replacement/tasks.md`: task 1 result                                                                                       |
| `0750d23c` | `.plans/list.md`: updated date                                                                                                             |
| (this one) | tasks 2 and 3 results, plan front matter to `in-progress` on this branch, this handoff                                                     |

Tasks done: 1 (disk test), 2 (git PR), 3 (pre-checks). Tasks 4 to 10 not started. **No cluster change has been made.**

## Decisions and context

- Why: osd.2 on mc3 is a Crucial MX500 500 GB at 81 % worn (19 % life left on 2026-12-01). mc1 and mc2 (24 % and 27 % left) follow later with
  the same procedure; the owner is looking for two more used PM883s (`.plans/TODO.md`, SATA OSD item).
- New disk: used Samsung PM883 960 GB, model `SAMSUNG MZ7LH960HAJR-00005`, firmware HXT7404Q, 512-byte logical and 4096-byte physical
  sectors. The owner has the serial; **do not write it into any repo file**.
- Order and reasons are in plan.md "Decisions": swap first, purge after (the purge in task 7 is the point of no return); the filter PR merges
  only after the purge and uncordon, so Rook's prepare job runs once on a clean disk.
- Data cannot be drained first (3 hosts, size 3, failureDomain host): from task 4 until backfill ends the cluster runs on 2 copies.
- tuppr window: Sunday 07:00 to 11:00 Europe/Warsaw (next 2026-12-06). Do not run tasks 4 to 9 across it.
- `cluster/.tools/wipe-rook.yaml` wipes every MX500 on all nodes: never use it here.

## Tests and results

| Check                                | Command / method                                                                  | Date / host             | Result  | Evidence / reason                                                                                                                              |
| ------------------------------------ | --------------------------------------------------------------------------------- | ----------------------- | ------- | ---------------------------------------------------------------------------------------------------------------------------------------------- |
| PM883 extended SMART self-test       | `smartctl -d sat[,12] -t long` over USB (ASMedia ASM1156) on Windows              | 2026-12-01, owner's PC  | NOT RUN | Aborted by host at 90 % four times: the adapter cancels it. Replaced by the full read below                                                    |
| PM883 full surface read              | WSL `dd if=/dev/sdX of=/dev/null bs=4M iflag=direct`                              | 2026-12-01, owner's PC  | PASS    | 960,197,124,096 bytes, no I/O error, 409 MB/s; attrs 5, 179, 181 to 184, 187, 195, 197, 199 still 0; 242 +1,875,387,313 (whole disk); 241 same |
| Render, kubeconform, promtool        | `.taskfiles/lint/resources/check-manifests.sh rook-ceph-cluster prometheus-stack` | 2026-11-30, `2d9787ac`  | PASS    | includes the new `smart.promtool.yaml`                                                                                                         |
| `task lint:all`                      | as named                                                                          | 2026-11-30              | PASS    | only pre-existing findings in untouched files                                                                                                  |
| Pre-checks (task 3)                  | read-only kubectl, ceph toolbox, Prometheus                                       | 2026-12-01 22:57 Warsaw | PASS    | details in tasks.md task 3; re-run before task 4                                                                                               |
| by-id name of the PM883 in mc3       | `talosctl get disks`                                                              | —                       | NOT RUN | disk not installed yet (task 5); must match the filter                                                                                         |
| `check-plans`, prettier on `.plans/` | `.agents/bin/check-plans`, `npx prettier --check`                                 | 2026-12-01, this commit | PASS    |                                                                                                                                                |

## Risks and missing permissions

- Risks: a second disk failure during backfill (mc1 and mc2 are 76 % and 73 % worn, SMART clean); drain blocked by a PDB (all CNPG primaries
  were on mc2 on 2026-12-01, re-check); Rook not picking up the disk (prepare job log, leftover RAID metadata from the seller's MegaRAID).
- Authority: `AGENTS.md` (Permissions and Consent), `.agents/policy/permissions.md`. Ceph exec beyond `status`, `health detail`, `df`,
  `osd perf`, `osd tree`, `config get` is a mutation.
- Delivery: commit is allowed; push to `fix/ceph-osd-pm883` was done on the owner's instruction. Further pushes, removing the draft or the
  label, and the merge need a new instruction. The merge is a GitOps trigger (task 8): fresh consent with an impact statement.
- Runtime: **NOT AUTHORIZED**. Every command in tasks 4, 6, 7, 8, 9 (blocks marked `consent-gated`) needs the owner's consent in the new
  session, per action. Consent from the earlier session does not carry over; there was none for any mutation anyway.
- Elevated session: node exec or file reads on nodes go through the owner's elevated session (only needed if task 5 falls back to an
  in-node self-test, which is no longer needed).

## Exact next step

Re-run the task 3 pre-checks (read-only; they are a few hours old), then ask the owner for consent to task 4 and run its commands one at a
time, checking each result:

```sh consent-gated
kubectl -n rook-ceph exec deploy/rook-ceph-tools -- ceph osd set noout
kubectl cordon mc3
kubectl drain mc3 --ignore-daemonsets --delete-emptydir-data
TALOSCONFIG=/workspaces/home-ops/provision/talos/clusterconfig/talosconfig talosctl shutdown --nodes 192.168.48.4
```

Expected: mc3 `NotReady`, `ceph status` shows 1 mon and 1 OSD down, PGs degraded but active, workloads running on mc1 and mc2. Then the owner
swaps the disk (task 5).

Remaining: tasks 5 to 10 in [tasks.md](tasks.md). Rollback until task 7: power off mc3, put the MX500 back, power on,
`ceph osd unset noout` (consent). After task 7 there is no quick rollback.

Gotchas from the earlier session:

- Prometheus: run `kubectl -n monitoring port-forward svc/prometheus-stack-kube-prom-prometheus 19090:9090` as its own background task; a
  `pkill -f` on that pattern inside the same shell command kills the shell itself.
- Do not write scratch files into the primary checkout; use the session scratchpad.
- App names for `check-manifests.sh` are `rook-ceph-cluster` and `prometheus-stack` (`task lint:manifests -- rook-ceph` reports "not an
  enabled app").

## Receiver preflight

1. Read `AGENTS.md`, plan.md and tasks.md; confirm profile STANDARD, topology SOLO, no other writer on this branch.
2. In the worktree: `.agents/bin/worktree-preflight` (exit 0), `git status` clean, `git log -1` at or after this commit, `gh pr view 6550`
   still draft with `do-not-merge`.
3. Nothing here is consent. Ask the owner before task 4.
