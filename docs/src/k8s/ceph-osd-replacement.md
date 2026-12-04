# Replace a Ceph OSD disk

How to swap the SATA OSD disk of one mc node, as done for mc3 on 2026-12-02 (worn Crucial MX500 500 GB to a used Samsung PM883 960 GB).
mc1 and mc2 followed on 2026-12-04 (results at the end), so all three OSDs are PM883s now. The mc3 run with every result is archived in
`.archive/.plans/mc3-osd-replacement/`, the disk choice and purchase history in `.archive/TODO.md` ("Moved 2026-12-04 (SATA OSD disks)");
both are history, check the live state first.

Every cluster command below changes runtime state and needs the owner's consent in the session, per action (`AGENTS.md`, Permissions and
Consent). Ceph exec beyond `status`, `health detail`, `df`, `osd perf`, `osd tree` and `config get` counts as a mutation.

## Facts that shape the procedure

| Node | IP           | OSD     |
| ---- | ------------ | ------- |
| mc1  | 192.168.48.2 | `osd.1` |
| mc2  | 192.168.48.3 | `osd.0` |
| mc3  | 192.168.48.4 | `osd.2` |

Check the mapping before starting: `ceph osd tree` (the OSD under the host).

- **No drain of data first.** Three hosts, pools `size 3`, `failureDomain: host`: there is nowhere to move the copies. From the shutdown
  until backfill ends the cluster runs on 2 copies (readable and writable at `min_size` 2). A second disk failure in that window stops I/O
  on the affected PGs.
- **Rook only takes disks its filter names.** `devicePathFilter` in `cluster/apps/core/rook-ceph/cluster/values.yaml` lists disk models by
  their `/dev/disk/by-id/ata-<model>_<serial>` prefix, not serials. A new model needs a PR before it can become an OSD. The suffix matters:
  `MZ7LH960HAJR-00005` is listed; another suffix or a Dell/HPE variant is not. Ask the seller for the full model number.
- **A model already in the filter means no PR, and the OSD is created at the uncordon.** The operator prepares the disk as soon as the
  node is schedulable again (mc1: new OSD up 2 minutes after the uncordon), so the wipe (step 6) must be done before step 7.
- **Swap first, purge after.** Until `ceph osd purge`, putting the old disk back restores the OSD as it was. The purge is the point of no
  return, so it comes only after the new disk is checked in the node.
- **Merge the filter PR only after the purge and the uncordon**, so the prepare job runs on a clean disk on a schedulable node.
- **`SATAWearHigh` reads both models:** attribute 202 `Percent_Lifetime_Remain` (MX500) and 177 `Wear_Leveling_Count` (PM883), normalized
  value = % life left. A new model with another wear attribute needs the rule and its test (`cluster/apps/system/prometheus-stack/tests/smart.promtool.yaml`) extended.
- Never use `cluster/.tools/wipe-rook.yaml` for this: it is a full Rook reset. Its disk filter still names only the MX500, so since
  2026-12-04 it matches no OSD disk; change the filter before any full reset.
- Do not run it across the tuppr window (Sunday 07:00 to 11:00 Europe/Warsaw).

## Choosing a disk

From the owner's decision of 2026-11-30 (history in `.archive/TODO.md`, "Moved 2026-12-04 (SATA OSD disks)"):

- **Form factor:** 2.5" SATA, 7 mm; the M720q's M.2 slot holds the system disk.
- **Power-loss protection (PLP)** so Ceph's sync writes are acknowledged from cache: the PM883s commit in about 1 ms against 4 to 9 ms on
  the consumer MX500s they replaced. Consumer disks (for example the 870 EVO) were rejected for that reason.
- **Endurance is not the limit:** about 31 GB of host writes a day per OSD disk is about 0.03 DWPD on 960 GB.
- **Used data-centre disks**, because new ones cost about 2,150 zł and more each in late 2026. Samsung PM883 960 GB (`MZ7LH960HAJR-00005`,
  1.3 DWPD) was chosen; SM863 / SM863a, Intel S4510 / S4610 and Micron 5300 PRO are acceptable alternatives, PM863 / PM863a only if clearly
  cheaper (age). Buy from an EU seller with returns, with a SMART readout showing `Wear_Leveling_Count` 90 or more and the reallocated,
  runtime bad block and uncorrectable counts at 0, and ask for the full model suffix (see the filter below). Test each disk within the
  return period (step 1).

## Steps

1. **Test the new disk off-cluster.** SMART readout, then a full read: over the owner's USB adapter (ASMedia ASM1156) the extended self-test
   is aborted by the host at 90 %, so read the disk end to end instead (WSL `wsl --mount --bare`, then
   `dd if=/dev/sdX of=/dev/null bs=4M iflag=direct`, about 40 minutes for 960 GB). Pass: no I/O error, attributes 5, 179, 181 to 184, 187,
   195, 197 and 199 still 0 after the read. Note model, firmware and sector sizes (`smartctl -i`). Return the disk if it fails.
   SMART does not work inside WSL: `wsl --mount` passes the disk through a virtual SCSI layer that drops the ATA pass-through commands
   (`Read Device Identity failed: scsi error unsupported scsi opcode`). Read SMART on Windows with
   `"C:\Program Files\smartmontools\bin\smartctl.exe" -d sat -i -A /dev/sdX` (admin shell; `/dev/sdb` is `\\.\PHYSICALDRIVE1`) while the
   disk is not mounted in WSL, before and after the read. Two disks read in parallel on the adapter ran at 219 MB/s each (73 minutes).
   Attribute 242 (`Total_LBAs_Read`) rises by about 1,875,387,000 sectors when the whole 960 GB disk was read.
2. **PR (no effect until merged), only for a new model:** add the model to `devicePathFilter`; extend `SATAWearHigh` if the wear attribute is new.
   Render and lint (`.taskfiles/lint/resources/check-manifests.sh rook-ceph-cluster prometheus-stack`). Open it as a draft with `do-not-merge`.
3. **Pre-checks (read-only), the same day:** `ceph status` `HEALTH_OK`, all PGs `active+clean`; SMART health 1 and error counts 0 on the
   two other nodes; no tuppr run in progress; last CNPG and VolSync backups succeeded; `kubectl get pdb -A`. **The CNPG primary PDBs allow 0
   disruptions:** if any primary runs on the node to drain, the drain blocks. On 2026-12-01 and 12-02 all eight primaries were on mc2, so
   mc2's swap needs a CNPG switchover of each first (consent). On 2026-12-04 they were all still on mc2.
   **CNPG switchover without the `cnpg` plugin** (it is in neither workspace): set the target in the cluster status, one cluster at a
   time, and wait for `Cluster in healthy state` (about 25 seconds each, a few seconds without writes):

   ```sh
   kubectl -n <ns> patch clusters.postgresql.cnpg.io <cluster> --subresource=status --type=merge -p \
     '{"status":{"targetPrimary":"<replica-pod>","targetPrimaryTimestamp":"'$(date -u +%Y-%m-%dT%H:%M:%S.%6NZ)'","phase":"Switchover in progress","phaseReason":"Switching over to <replica-pod>"}}'
   kubectl -n <ns> get clusters.postgresql.cnpg.io <cluster> -o jsonpath='{.status.currentPrimary} {.status.phase}'
   ```

   Read the replica's name first (`-l cnpg.io/cluster=<cluster>,cnpg.io/instanceRole=replica`). Check `cnpg_pg_replication_streaming_replicas`
   is 1 on the new primary.
   **CPU room:** compare the drained node's pod requests with what is free on the other two (`kubectl describe node`, "Allocated
   resources"). On 2026-12-04 mc2 and mc3 were at 95 and 99 % of allocatable CPU requests. **Ceph metrics on:** no `metricsDisabled`
   experiment running and no silences on Ceph alerts, so a real failure during the degraded window alerts.

4. **Drain and shut down (consent):**

   ```sh
   kubectl -n rook-ceph exec deploy/rook-ceph-tools -- ceph osd set noout
   kubectl cordon <node>
   kubectl drain <node> --ignore-daemonsets --delete-emptydir-data
   TALOSCONFIG=/workspaces/home-ops/provision/talos/clusterconfig/talosconfig talosctl shutdown --nodes <ip>
   ```

   Expected: the node `NotReady`, 1 mon out of quorum, 1 OSD down, every PG active (`active+undersized`, some `+degraded`). Pending pods:
   the node's mon and OSD, and one `adguard-home-replica` (anti-affinity, the other replicas run).
   mc2 (2026-12-04): Prometheus runs there; its pod and the others with `ceph-block` volumes waited 2 to 3 minutes on mc1 for the
   volumes to detach from mc2 (`FailedAttachVolume ... waiting on detach`), so the metrics were gone until about 3 minutes after the
   shutdown. Watch from the CephCluster status (`.status.ceph.details`) meanwhile. The CNPG replicas whose primary is on the other
   surviving node move; the rest stay Pending until the uncordon.
   mc1 (2026-12-04): about 20 pods were Pending for about 3 minutes with `Insufficient cpu` or not yet tried, then the scheduler placed
   all but the adguard-home primary, one CNPG replica (anti-affinity), the mon and the OSD. The two Envoy gateway pods took about 3
   minutes to terminate, so the drain returned late; wait for it before the shutdown.

5. **Swap the disk (owner) and check it (read-only):** after power-on the node stays cordoned and the old OSD pod stays `Pending`.
   `talosctl -n <ip> get disks <dev> -o yaml`: model, size, sector size and the by-id name, which must match the filter; the owner checks the
   serial against the purchase (do not write serials of new disks into the repo). `talosctl -n <ip> get discoveredvolumes`: signatures.
6. **Wipe the new disk (consent):** re-check the device is the new disk (model, size, WWID) immediately before, then
   `talosctl -n <ip> wipe disk <dev> --method FAST`. Never the NVMe system disk. A used server disk can carry RAID metadata Talos does not
   show, so wipe even when `discoveredvolumes` is empty; `--method ZEROES` (about 30 minutes) if Rook still rejects it.
7. **Purge the old OSD and uncordon (consent, point of no return):**

   ```sh
   kubectl -n rook-ceph exec deploy/rook-ceph-tools -- ceph osd out osd.<id>
   kubectl -n rook-ceph delete deployment rook-ceph-osd-<id>
   kubectl -n rook-ceph exec deploy/rook-ceph-tools -- ceph osd purge <id> --yes-i-really-mean-it
   kubectl uncordon <node>
   ```

   Expected: no `osd.<id>`, host weight 0, the mon back in quorum within a minute or two, `OSD count 2 < osd_pool_default_size 3`.
   The uncordon starts a prepare run at once; with the old filter its log shows the new disk as `available` but skipped by the filter,
   which confirms the wipe.

8. **Merge the PR (GitOps trigger, consent); skip when there is no PR (model already listed).** Rebase or merge `main` first if it conflicts. The `main` ruleset needs a code-owner approval,
   so the owner merges. ArgoCD applies within a minute; the operator reran the prepare jobs within 2 minutes without a restart and the new
   OSD (usually the same id) came up about 4 minutes after the merge. If nothing happens in 10 minutes, ask before restarting the operator.
9. **Backfill, then clear the flag (consent):** wait for all PGs `active+clean` (mc3: about 80 minutes for 266 GiB of data at 43 to 70
   MiB/s, client I/O unaffected). Rook clears its own per-host NOOUT flag; then `ceph crash ls-new` (archive after reading, consent) and
   `ceph osd unset noout`. Done when `HEALTH_OK` and no flags.
   **Faster backfill (consent, temporary):** under mClock the limit is `osd_max_backfills` 1 (one PG at a time onto the new OSD; the
   disks stay 10 to 20 % busy), and the `high_recovery_ops` profile alone did not change the rate on mc1 (47 against 50 MiB/s). With
   `ceph config set osd osd_mclock_profile high_recovery_ops`, `ceph config set osd osd_mclock_override_recovery_settings true` and
   `ceph config set osd osd_max_backfills 3` it went to 90 to 134 MiB/s, commit latency up to 8 ms on the new OSD. Remove all three
   with `ceph config rm osd <option>` before `unset noout`. More than 3 does not help: the nodes have 1 Gbit/s links and the new OSD
   receives every copy over one link (mc2: 115 to 119 MiB/s with 3, the link's limit; more would only crowd out client I/O and OSD
   heartbeats).
10. **Verify and record:** `smartctl_device` shows the new model on the node, the wear attribute about the seller's value, no `SATAWearHigh`;
    `ceph osd perf` next to the other OSDs. Update the hardware tables in [ceph-write-load.md](ceph-write-load.md) and the
    `node-disk-health` skill.

Rollback until step 7: shut down, put the old disk back, power on, `ceph osd unset noout`. After step 7 the old disk can only come back as
a new OSD (wipe and backfill).

## Result on mc3 (2026-12-02)

- New `osd.2`: PM883 960 GB, CRUSH weight 0.873 (the MX500s are 0.455; with three hosts and size 3 each host still holds one full copy).
- `ceph osd perf` after backfill: 1 ms on the PM883 against 4 ms on the MX500s (data-centre disk with power-loss protection).
- Wear: `Wear_Leveling_Count` 98 (% left), against 19 % left on the MX500 it replaced.

## Result on mc1 (2026-12-04)

- New `osd.1`: PM883 960 GB (firmware HXT7404Q), the same id, `Wear_Leveling_Count` 98, commit latency 1 ms (the mc2 MX500: 5 ms).
  The MX500 it replaced had 23 % life left (77 % used, 233.7 GB held); keep it labelled as a spare, like the one from mc3.
- Off-cluster test of both disks bought for mc1 and mc2: no read error, all error attributes 0 before and after. The mc2 disk has the
  older firmware HXT7304Q, 97 % life left, about 96 TB written; the firmware is left as it is.
- Timeline (UTC): drain 20:18, shutdown 20:21, back up 20:27, wipe, purge and uncordon by 20:29, new OSD up 20:31, backfill done
  21:17 (about 208 GB written to the new OSD; 8 minutes at 50 MiB/s with the defaults, the rest at 90 to 134 MiB/s after the settings in step 9). 59 minutes on two copies.
- No PR: the model was already in the filter. A second operator reconcile at 20:55 ran another prepare job, which skipped the disk
  (`contains a filesystem "ceph_bluestore"`). The `ceph_*` metrics were gone for about 30 seconds then, most likely the mgr respawning
  in place (restart count stays 0).

## Result on mc2 (2026-12-04)

- New `osd.0`: PM883 960 GB (firmware HXT7304Q), the same id, `Wear_Leveling_Count` 97, commit latency 0 to 1 ms. The MX500 it replaced
  had 26 % life left (74 % used, 233.8 GB held). Its `Current_Pending_ECC_Cnt` (197) went 0 to 1 at 21:13 near the end of mc1's
  backfill and back to 0 by 21:38, with no read error in the OSD or kernel log and no inconsistent PG.
- All three OSDs are now 894 GiB with CRUSH weight 0.873 and about 21.8 % used each; `ceph-blockpool` MAX AVAIL went from 293 to 654 GiB.
- Timeline (UTC): CNPG switchovers 21:34 to 21:38 (all eight primaries, by status patch), drain 21:40, shutdown 21:43, back up 21:47,
  wipe, purge and uncordon by 21:48, new OSD up 21:50, backfill done 22:35 (about 50 MiB/s until 21:53, then 115 to 119 MiB/s). About 55
  minutes on two copies.
- Right after the uncordon the Prometheus pod was deleted on mc1 and recreated on mc2 (no eviction or pressure event; the deleter was not
  found), and a prepare job for mc3 stayed Pending for a while with `Insufficient cpu`; neither affected the backfill.
