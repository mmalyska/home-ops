# Tasks: replace the Ceph OSD disk on mc3

Every task stands alone. Shared facts: mc3 is `192.168.48.4`, its OSD is `osd.2` (verify in task 3), the new disk is a used Samsung PM883 960 GB
(`MZ7LH960HAJR-00005`). Talos commands need `TALOSCONFIG=/workspaces/home-ops/provision/talos/clusterconfig/talosconfig`. Ceph commands run in
the toolbox: `kubectl -n rook-ceph exec deploy/rook-ceph-tools -- ceph <args>`; only `ceph status`, `ceph health detail`, `ceph df`,
`ceph osd perf`, `ceph osd tree` and `ceph config get` are read-only (`.agents/policy/permissions.md`), everything else needs the owner's
consent in the session. Do not run anything in this file on the strength of the plan alone.

## 1. Self-test the PM883 before it goes into mc3 (owner, off-cluster)

- [x] On a PC with smartmontools (or GSmartControl): `smartctl -t long /dev/<disk>`, wait about 60 minutes, then `smartctl -a /dev/<disk>`.
- Done when: the self-test log shows `Completed without error`, attributes 5, 179, 181, 182, 183, 187, 197 and 199 are 0, and 177
  `Wear_Leveling_Count` is still 98 or close. Any read failure: return the disk, stop here.
- If no PC is available, the test runs in task 5 instead (exec, consent).
- Result 2026-12-01: done, passed by a full read instead of the self-test. Over the owner's USB adapter (ASMedia ASM1156) on Windows the
  extended self-test was aborted by the host at 90 % remaining four times (`-d sat` and `-d sat,12`), so the disk was read end to end in WSL
  (`wsl --mount --bare`, `dd if=/dev/sdX of=/dev/null bs=4M iflag=direct`): 960,197,124,096 bytes, no I/O error, 409 MB/s. Before and after:
  attributes 5, 179, 181 to 184, 187, 195, 197 and 199 all 0, 180 spare blocks 2,865, 177 at 98, 241 unchanged, 242 rose by 1,875,387,313
  sectors (the whole disk). smartctl `-i`: model `SAMSUNG MZ7LH960HAJR-00005`, firmware HXT7404Q, 512-byte logical, 4096-byte physical sectors.

## 2. Prepare the git PR (no effect until merged)

- [x] New worktree and branch, e.g. `.worktrees/fix/ceph-osd-pm883` on `fix/ceph-osd-pm883` from `origin/main`; run `.agents/bin/worktree-preflight`.
- [x] `cluster/apps/core/rook-ceph/cluster/values.yaml`: `devicePathFilter: /dev/disk/by-id/ata-(CT500MX500SSD1|SAMSUNG_MZ7LH960HAJR-00005)_.*`
      and a comment that it names models, not serials. Update the comments that call the OSD disks "consumer-grade Crucial MX500" so they stay true.
- [x] `cluster/apps/system/prometheus-stack/templates/prometheusrule-smart.yaml`, `SATAWearHigh`: `attribute_name=~"Percent_Lifetime_Remain|Wear_Leveling_Count"`.
      Add a promtool rule test for both attributes, wired like `cluster/apps/system/prometheus-stack/tests/upgrade-alerts.promtool.yaml`.
- [x] Render and lint: `helm template` in both app folders, `task lint:all`, `task lint:manifests -- rook-ceph`, `task lint:manifests -- prometheus-stack`
      (read the output, the tasks always exit 0).
- [x] Commit. Push and PR only on the owner's instruction. Do not merge: the merge is task 8.
- Done when: the rendered CephCluster has the new filter and the rule test passes.
- Result 2026-12-01: done. Commit 2d9787ac on `fix/ceph-osd-pm883`, PR #6550 opened on the owner's instruction as a draft with
  `do-not-merge`. `check-manifests.sh rook-ceph-cluster prometheus-stack` PASS (render, kubeconform, promtool with the new
  `tests/smart.promtool.yaml`).

## 3. Pre-checks (read-only)

- [x] `ceph status`: `HEALTH_OK`, all PGs `active+clean`. `ceph osd tree`: `osd.2` under host `mc3`, `up`, `in`.
- [x] Prometheus: `smartctl_device_smart_status{device="sda"}` is 1 on mc1 and mc2, reallocated and uncorrectable counts 0.
- [x] `kubectl get talosupgrade,kubernetesupgrade -A`: no run in progress; the time is outside Sunday 07:00 to 11:00 Europe/Warsaw.
- [x] Last CNPG and VolSync backups succeeded (`kubectl get backups.postgresql.cnpg.io -A`, `kubectl get replicationsource -A`).
- [x] `kubectl get pdb -A`: nothing with 0 allowed disruptions that has pods on mc3.
- Done when: all pass. Any failure: stop and report.
- Result 2026-12-01 22:57 Europe/Warsaw: all pass. `HEALTH_OK` (only the 4 long-muted AUTH_* warnings), 169 PGs `active+clean`, 3 mons,
  3 OSDs up and in, `osd.2` under `mc3`, 650 GiB of 1.4 TiB used. SMART health 1 on mc1 to mc3, uncorrectable, pending, NAND reallocation
  and CRC counts 0; life left mc1 24 %, mc2 27 %, mc3 19 % (`SATAWearHigh` firing for mc3, expected). tuppr `MaintenanceWindow`, Kubernetes
  upgrade `Completed`. CNPG backups of all 8 clusters `completed` that night, all 28 VolSync sources `Successful` within 24 h. The 8 CNPG
  primary PDBs allow 0 disruptions but every primary was on mc2; Ceph PDBs allow 1. mc3 ran 57 pods, none failing.
  Re-run task 3 before task 4 if more than a few hours have passed.

## 4. Drain and shut down mc3 (consent)

```sh consent-gated
kubectl -n rook-ceph exec deploy/rook-ceph-tools -- ceph osd set noout
kubectl cordon mc3
kubectl drain mc3 --ignore-daemonsets --delete-emptydir-data
TALOSCONFIG=/workspaces/home-ops/provision/talos/clusterconfig/talosconfig talosctl shutdown --nodes 192.168.48.4
```

- Done when: mc3 is `NotReady`, `ceph status` shows 1 mon and 1 OSD down with PGs degraded but active, workloads running on mc1 and mc2.
- Result 2026-12-02 about 09:50 Europe/Warsaw: done, with the owner's consent. Task 3 re-run at 09:44 first: all pass (same as 12-01; every
  CNPG primary still on mc2). The auto-mode classifier denied the first `noout` call; it ran after the owner confirmed again. Drain finished
  without a PDB block. After shutdown: mc3 `NotReady,SchedulingDisabled`, mon `h` out of quorum (`d,g` in), `osd.2` down, `noout` set,
  169 PGs active (90 `active+undersized`, 79 `active+undersized+degraded`, 33.3 % objects degraded). Pending: `rook-ceph-mon-h`,
  `rook-ceph-osd-2` (mc3-pinned) and one `adguard-home-replica` (anti-affinity, the other replicas run); everything else Running.

## 5. Swap the disk and check it in mc3 (owner, then read-only)

- [x] Owner: replace the MX500 with the PM883 (label the MX500 "mc3 osd.2, 80 %"), power on.
- [x] `kubectl get node mc3` until `Ready` (it stays cordoned). The `rook-ceph-osd-2` pod will crash-loop: expected, its disk is gone.
- [x] `talosctl -n 192.168.48.4 get disks -o yaml`: the SATA disk shows model `SAMSUNG MZ7LH960HAJR-00005`, the serial from the purchase,
      about 960 GB, and its logical sector size (512 expected; 4096 is also fine for BlueStore, record which). Record its device path and the
      `/dev/disk/by-id/ata-...` name; it must match the filter in task 2, otherwise fix the PR.
- [x] `talosctl -n 192.168.48.4 get discoveredvolumes`: note any partition, filesystem or RAID signature on the PM883.
- [x] Not needed (task 1 was done). If task 1 was skipped: run the long self-test through the owner's elevated session in the mc3 `smartmon-exporter` pod
      (`smartctl -t long`, then `smartctl -l selftest` after about 60 minutes), with the owner's consent for the exec.
- Result 2026-12-02 about 10:10 Europe/Warsaw: mc3 `Ready,SchedulingDisabled`. `sda`, SATA, model `SAMSUNG MZ7LH960`, 960,197,124,096 bytes
  (same as the task 1 read), 512-byte logical sectors, io size 4096. by-id `ata-SAMSUNG_MZ7LH960HAJR-00005_<serial>`: matches the task 2
  filter. `discoveredvolumes`: no partition table, filesystem or other signature on `sda`. NVMe system disk is `nvme0n1`. `rook-ceph-osd-2`
  is `Pending` (node cordoned) rather than crash-looping. Serial checked by the owner against the purchase (not recorded here).
- Done when: model, serial, size and by-id name are confirmed. A wrong or failing disk: shut down, put the MX500 back, power on,
  `ceph osd unset noout` (consent), stop.

## 6. Wipe the PM883 (destructive, consent)

Skip if task 5 found no signature at all. Run `talosctl wipe disk --help` first to confirm the flags on the running Talos version.

```sh consent-gated
TALOSCONFIG=/workspaces/home-ops/provision/talos/clusterconfig/talosconfig talosctl -n 192.168.48.4 wipe disk <device-from-task-5> --method FAST
```

- [x] `talosctl -n 192.168.48.4 get discoveredvolumes` again: no signature left on the PM883. If one remains (RAID metadata at the end of the
      disk), repeat with `--method ZEROES` (about 30 minutes for 960 GB), with consent.
- Result 2026-12-02: run although task 5 found no signature, on the owner's call (MegaRAID metadata Talos might not detect). `sda`
  re-checked as the PM883 (model, size, WWID) right before; `wipe disk sda --method FAST` exit 0; `discoveredvolumes sda`: no signature.
- Never pass the NVMe system disk. Check the device name against the model and serial from task 5 immediately before running.

## 7. Purge osd.2 and uncordon (consent; point of no return)

```sh consent-gated
kubectl -n rook-ceph exec deploy/rook-ceph-tools -- ceph osd out osd.2
kubectl -n rook-ceph delete deployment rook-ceph-osd-2
kubectl -n rook-ceph exec deploy/rook-ceph-tools -- ceph osd purge 2 --yes-i-really-mean-it
kubectl uncordon mc3
```

- Done when: `ceph osd tree` has no `osd.2` and host `mc3` is empty, `rook-ceph-osd-2` does not come back, mc3 is schedulable and its pods
  (mon, crashcollector, exporter) are running. `ceph status` shows 3 mons in quorum, 2 OSDs, PGs `undersized+degraded`.
- Result 2026-12-02 about 10:30 Europe/Warsaw: done, with the owner's consent, four commands one at a time, each OK. `ceph osd tree`: no
  `osd.2`, host `mc3` weight 0. Deployment `rook-ceph-osd-2` NotFound. mc3 `Ready`; mon-h, crashcollector, exporter, discover and CSI
  plugins Running on it; quorum `d,g,h`. 2 OSDs up and in, 20 remapped PGs; PGs 79 `active+undersized+degraded`, 70 `active+undersized`,
  19 `active+clean+remapped`, 1 `active+clean`. Extra warning `OSD count 2 < osd_pool_default_size 3` (expected). No pod outside Running
  or Completed cluster-wide. Health also lists a NOOUT flag on 1 OSD or CRUSH node besides the global `noout`: check and clear in task 9.

## 8. Merge the PR from task 2 (GitOps trigger, consent)

- [x] Impact statement for the owner: ArgoCD syncs the CephCluster with the new filter; the operator runs the OSD prepare job on every node; it
      matches only the PM883 on mc3, creates a new OSD there (likely id 2 again) and backfill of about 232 GB starts. Existing OSDs keep running.
      Rollback before the OSD exists: revert the PR.
- [x] After merge: ArgoCD webhook applies within about a minute (`argocd app get` or the CephCluster's `spec.storage.devicePathFilter`).
- [x] `kubectl -n rook-ceph get pods -l app=rook-ceph-osd-prepare -o wide` and the mc3 prepare job's log: the PM883 is provisioned.
      If the operator did not reconcile within about 10 minutes, ask the owner before restarting it (`kubectl -n rook-ceph rollout restart deploy/rook-ceph-operator`).
- Done when: `ceph osd tree` shows a new OSD under `mc3`, `up` and `in`, with a weight of about 0.87.
- Result 2026-12-02: done. Before the merge the branch conflicted with `main` (#6552 had turned the Ceph dashboard off next to the filter);
  `origin/main` was merged into the branch, both changes kept, `check-manifests.sh` PASS. CI green; the `main` ruleset needs a code-owner
  approval, so the owner merged #6550 at 09:24 UTC (squash `9e49538b`). The uncordon in task 7 had already triggered a prepare run at
  09:19 UTC with the old filter: the mc3 log showed `device "sda" is available` and `skipping device "sda" that does not match the device
  filter`, so the wipe was good. ArgoCD applied the new filter within a minute, the operator reran the prepare jobs at 09:26 without a
  restart, and the new `osd.2` (weight 0.87329, bluestore on `sda`, non-rotational, 960,197,124,096 bytes) was `up` and `in` at about 09:28.

## 9. Backfill and clear the flag (consent for the flag)

- [x] Watch `ceph status` until `HEALTH_OK` and all PGs `active+clean` (rough estimate 1 to 3 hours for about 232 GB). The new OSD's larger CRUSH
      weight changes nothing while there are three hosts and size 3: every host holds one copy.

```sh consent-gated
kubectl -n rook-ceph exec deploy/rook-ceph-tools -- ceph osd unset noout
```

- [x] `ceph crash ls-new`: archive crashes from the old osd.2 pod after reading them (`ceph crash archive-all`, consent).
- Done when: `HEALTH_OK`, no flags set.
- Result 2026-12-02: done, with the owner's consent. Backfill ran from about 09:28 to 10:46 UTC at 43 to 70 MiB/s, client I/O normal. The
  per-host NOOUT flag from task 7 was gone once the new OSD came up (Rook clears its own maintenance flag). `ceph crash ls-new` was empty,
  so nothing was archived. `ceph osd unset noout`, then `HEALTH_OK` (only the muted AUTH_* warnings), 169 PGs `active+clean`, 3 OSDs up
  and in, 625 GiB of 1.8 TiB used.

## 10. Verify monitoring and update the docs

- [x] Prometheus: `smartctl_device{node="mc3",device="sda"}` shows `MZ7LH960HAJR-00005`; `smartctl_device_attribute{node="mc3",attribute_name="Wear_Leveling_Count",attribute_value_type="value"}` returns about 98;
      no `SATAWearHigh` for mc3. Ceph write latency for the new OSD (`ceph osd perf`) noted next to mc1 and mc2.
- [x] `docs/src/k8s/ceph-write-load.md` hardware table, `.agents/skills/node-disk-health/SKILL.md` disk tables (then `.agents/bin/sync-skills`),
      `.plans/TODO.md` SATA OSD item (mc3 done, open items renumbered), and a comment in `cluster/.tools/wipe-rook.yaml` that it only matches the MX500.
- [x] Set this plan to `shipped` and archive it ("Archive after Ship" in `.plans/README.md`), keeping the procedure for mc1 and mc2 in a doc
      (for example `docs/src/k8s/ceph-osd-replacement.md`) before archiving.
- Result 2026-12-02: Prometheus `smartctl_device` on mc3 `sda` shows `SAMSUNG MZ7LH960HAJR-00005`, `Wear_Leveling_Count` value 98, SMART
  status 1 on all three nodes, no `SATAWearHigh` for any node. `ceph osd perf` after backfill: `osd.2` (PM883) 1 ms, `osd.0` and `osd.1`
  (MX500) 4 ms. Docs updated in the archive PR: `docs/src/k8s/ceph-osd-replacement.md` (new, the procedure for mc1 and mc2),
  `ceph-write-load.md`, the `node-disk-health` skill, `wipe-rook.yaml`, the TODO item.
