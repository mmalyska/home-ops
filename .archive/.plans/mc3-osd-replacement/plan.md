---
status: shipped
owner: repository owner
profile: STANDARD
topology: SOLO
base_sha: b3bb57f1629d2b30d77539bb4475129e35cc8941
branch: fix/ceph-osd-pm883
worktree: .worktrees/fix/ceph-osd-pm883
pr: "#6520, #6550"
started: 2026-11-30
updated: 2026-12-02
---

# Plan: replace the Ceph OSD disk on mc3

## Goal

Replace osd.2, the worn Crucial MX500 500 GB (`CT500MX500SSD1`, 80 % used on 2026-11-30) in mc3, with the used Samsung PM883 960 GB
(`MZ7LH960HAJR-00005`) the owner bought on 2026-11-30, and end with `HEALTH_OK`, all PGs `active+clean`, SMART and a wear alert covering the new
disk, and the docs updated. mc1 and mc2 follow later with the same procedure (`.plans/TODO.md`, SATA OSD item).

## Context (checked 2026-11-30)

- Ceph: 3 OSDs, one per node, `osd.0` mc2, `osd.1` mc1, `osd.2` mc3 (pod labels and `ceph_osd_metadata`). Pools `ceph-blockpool` and the
  `ceph-filesystem` pools are `replicated size 3`, `failureDomain: host`; `cephObjectStores: []`. Each OSD holds about 232 GB. `HEALTH_OK`.
- Consequence: with three hosts and size 3 there is nowhere to move data. Taking osd.2 away leaves every PG `active+undersized+degraded` with two
  copies (still readable and writable at the default `min_size` 2) until the new OSD has backfilled about 232 GB. A second disk failure in that
  window stops I/O on the affected PGs; it does not lose data while one copy remains. So `ceph osd out` and a drain-first approach do nothing
  useful here.
- Rook v1.21.3 (`cluster/apps/core/rook-ceph/cluster/values.yaml`): `useAllDevices: false`, `devicePathFilter: /dev/disk/by-id/ata-CT500MX500SSD1_.*`,
  so the PM883 is ignored until the filter matches it. `managePodBudgets: true`, `osdMaintenanceTimeout: 30`; PDB `rook-ceph-osd` allows one
  disruption. All three ArgoCD apps (`operator`, `csi-drivers`, `cluster`) have `selfHeal: true`, so scaling the operator to 0 would be
  reverted: the procedure does not rely on it. Removing a disk that is gone and purging its OSD leaves the operator nothing to recreate.
- mc3 is also a control-plane node (etcd member) and runs a Ceph mon. Two of three keep quorum for both while it is off.
- tuppr: `TalosUpgrade/cluster` waits for its window, Sunday 07:00 to 11:00 Europe/Warsaw (next 2026-12-06). All nodes already run v1.14.7, the
  CR's version, so a run is a no-op unless a Renovate bump merges first. Do not schedule the swap inside the window.
- SMART: `smartmon-exporter` reads `/dev/sda` on mc1 to mc3; the PM883 will very likely be `sda` too. `SATAWearHigh` uses
  `Percent_Lifetime_Remain` (MX500 attribute 202), which the PM883 does not have: its wear is attribute 177 `Wear_Leveling_Count` (normalized
  value = % remaining). No MX500 series carries `Wear_Leveling_Count` (attribute list queried 2026-11-30), so a regex over both names is safe.
- The new disk, from the seller's SMART on 2026-11-30: 98 % life left, 29,205 power-on hours, about 88 TB written, every error counter 0,
  never self-tested, came from an AVAGO MegaRAID controller (may carry RAID metadata), tool showed 4096-byte sectors.
- `cluster/.tools/wipe-rook.yaml` wipes every `CT500MX500SSD1` disk on all three nodes. It is not used here.

## Decisions

1. **Order: swap the disk first, purge osd.2 after.** Purging while the MX500 is still in place would let Rook re-detect it. Until the purge,
   putting the MX500 back restores osd.2 as it was (with `noout` set it stays `in`), so the purge is the point of no return and comes only after
   the PM883 is verified in the node.
2. **The PM883 is checked before it is trusted:** extended SMART self-test (preferably on a PC before it goes into mc3, so a bad disk is returned
   without touching the cluster), model, serial, size and sector size from Talos, and any leftover partitions or RAID signatures removed.
3. **Filter change lands after the purge and the uncordon**, so the prepare job runs once, on a clean disk, on a schedulable node. The filter
   names the model, not the serial: `/dev/disk/by-id/ata-(CT500MX500SSD1|SAMSUNG_MZ7LH960HAJR-00005)_.*`, confirmed against the real by-id name
   in task 4.
4. **One PR for git changes** (`fix/` or `chore/` branch): the filter and the `SATAWearHigh` regex with a rule test. The filter part takes effect
   on merge, so the merge is the consent-gated step in task 7; the alert part is harmless to merge any time.
5. The old MX500 is kept, labelled, as an emergency spare only (80 % used), and wiped before any reuse.

## Risks and rollback

| Risk                                            | Mitigation                                                                                                                             |
| ----------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------- |
| PM883 faulty                                    | Self-test before install; until the purge (task 6) put the MX500 back and power on: osd.2 returns, `ceph osd unset noout`              |
| Another disk fails during backfill              | mc1 and mc2 SMART clean (2026-11-30); keep the window short; do it on a quiet day (no big downloads)                                   |
| Wrong disk wiped                                | Wipe only after Talos shows model `SAMSUNG MZ7LH960HAJR-00005` and the expected serial on that device path; never the NVMe system disk |
| Rook does not pick up the disk                  | Check prepare job logs (leftover signatures, filter typo); wipe again or fix the filter; restart the operator pod only with consent    |
| Drain blocked or pods do not fit on mc1 and mc2 | Same procedure as earlier node maintenance (`cluster-reference` skill); check PDBs before draining                                     |

After the purge there is no quick rollback: the MX500's old OSD is gone, and putting it back means wiping it and backfilling as a new OSD.

## Status

Shipped 2026-12-02: osd.2 on mc3 runs on the PM883, `HEALTH_OK`, no flags (results per task in [tasks.md](tasks.md)). The filter and wear
alert landed in #6550. The procedure for mc1 and mc2 is `docs/src/k8s/ceph-osd-replacement.md`; the open buying and swap work for them is
the SATA OSD item in `.plans/TODO.md`. [handoff.md](handoff.md) is the state of 2026-12-01, kept as history.
