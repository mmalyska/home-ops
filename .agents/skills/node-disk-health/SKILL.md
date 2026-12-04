---
name: node-disk-health
description: Use when auditing disk health, filesystem usage, or I/O on cluster nodes — especially when filesystem queries return incomplete results or a node's second drive is missing from metrics.
---

# Node Disk Health

## Overview

Each mc node (mc1/mc2/mc3) has **two drives with different visibility in Prometheus**. A filesystem-only query silently misses the SSD entirely because Ceph uses it as a raw block device with no mountpoint.

## Cluster Disk Topology

| Node | IP | Device | Model | Protocol | Size | Role | Visible in `node_filesystem_*`? |
|------|----|--------|-------|----------|------|------|--------------------------------|
| mc1 | 192.168.48.2 | `nvme0n1` → `nvme0n1p4` | **ADATA SX8200PNP** | NVMe | 512 GB (`/var` ~475 GiB) | OS + `/var` | ✅ Yes |
| mc1 | 192.168.48.2 | `sda` (was `sdb` once) ⚠️ | **Samsung PM883** (MZ7LH960HAJR-00005, since 2026-12-04) | SATA | 894.3 GiB | Ceph OSD-1 (raw block) | ❌ No |
| mc2 | 192.168.48.3 | `nvme0n1` → `nvme0n1p4` | **ADATA SX8200PNP** | NVMe | 512 GB (`/var` ~475 GiB) | OS + `/var` | ✅ Yes |
| mc2 | 192.168.48.3 | `sda` | **Samsung PM883** (MZ7LH960HAJR-00005, since 2026-12-04) | SATA | 894.3 GiB | Ceph OSD-0 (raw block) | ❌ No |
| mc3 | 192.168.48.4 | `nvme0n1` → `nvme0n1p4` | **ADATA SX8200PNP** | NVMe | 512 GB (`/var` ~475 GiB) | OS + `/var` | ✅ Yes |
| mc3 | 192.168.48.4 | `sda` | **Samsung PM883** (MZ7LH960HAJR-00005, since 2026-12-02) | SATA | 894.3 GiB | Ceph OSD-2 (raw block) | ❌ No |
| (4th node) | 192.168.48.5 | `nvme0n1` | FORESEE XP1000F256G | NVMe | 236 GiB | OS + `/var` | ✅ Yes |
| Jaskinia | 192.168.50.8 | `nvme0n1`, `nvme1n1` | — | NVMe | — | QNAP storage | ✅ SMART available |

> **Note — mc1 Ceph drive name is not stable (`sda` or `sdb`)** — After the NVMe replacement (2026-06-14) the Crucial MX500 then in mc1 was detected as `sdb`. After the 2026-10-09 reboot it was `sda` again, so the kernel name depends on probe order at boot; the PM883 that replaced it on 2026-12-04 came up as `sda`. Ceph is unaffected (uses device by-id). `smartmon-exporter` covers `/dev/sda`, `/dev/sdb`, and `/dev/nvme0n1` on all mc nodes (since 2026-06-14), so SMART coverage holds either way. Keep `device=~"sda|sdb"` in queries and confirm with `node_disk_info` (match on the model, `SAMSUNG_MZ7LH960HAJR-00005` on mc1 and mc3) rather than assuming a name.

**The trap:** `node_filesystem_size_bytes` only returns mounted filesystems. Ceph OSDs have no mountpoint — they are raw block devices. Always use `node_disk_io_time_seconds_total` to discover all block devices first, because device names (`sda` vs `sdb`) can shift after hardware replacement.

## Query Reference

### Step 1 — Discover all block devices (don't assume)

```bash
curl -s 'http://localhost:9090/api/v1/query' \
  --data-urlencode 'query=node_disk_io_time_seconds_total{job="node-exporter",instance=~"192.168.48.*"}' \
  | python3 -c "
import sys, json
d = json.load(sys.stdin)
from collections import defaultdict
by_node = defaultdict(list)
for r in d['data']['result']:
  by_node[r['metric']['instance']].append(r['metric']['device'])
for node in sorted(by_node):
  print(f'{node}: {sorted(by_node[node])}')
"
```

Expected: `nvme0n1`, `sda`, and many `rbd*` (Ceph RBD mapped volumes) per mc node.

### Step 2 — NVMe filesystem usage (`/var`)

```bash
curl -s 'http://localhost:9090/api/v1/query' \
  --data-urlencode 'query=(1 - node_filesystem_avail_bytes{fstype!~"tmpfs|rootfs|overlay|squashfs|fuse.*"} / node_filesystem_size_bytes{fstype!~"tmpfs|rootfs|overlay|squashfs|fuse.*"}) * 100' \
  | python3 -c "
import sys, json
d = json.load(sys.stdin)
from collections import defaultdict
by_node = defaultdict(list)
for r in d['data']['result']:
  by_node[r['metric']['instance']].append((float(r['value'][1]), r['metric']['mountpoint'], r['metric']['device']))
for node in sorted(by_node):
  print(f'\n{node}')
  for pct, mp, dev in sorted(by_node[node]):
    flag = ' *** CRITICAL' if pct > 85 else (' ** WARNING' if pct > 70 else (' (watch)' if pct > 50 else ''))
    print(f'  {pct:5.1f}%  {mp}  {dev}{flag}')
"
```

### Step 3 — SSD (Ceph OSD) I/O health

Capacity is tracked at the Ceph cluster level, not per-device. Use these for I/O health:

```bash
# Busy % — flag if sustained >50%
# mc2/mc3 use sda; mc1 is sda or sdb depending on boot (sdb 2026-06-14, sda since 2026-10-09, also after the 2026-12-04 disk swap)
curl -s 'http://localhost:9090/api/v1/query' \
  --data-urlencode 'query=rate(node_disk_io_time_seconds_total{device=~"sda|sdb",job="node-exporter",instance=~"192.168.48.*"}[5m]) * 100'

# Write throughput MiB/s
curl -s 'http://localhost:9090/api/v1/query' \
  --data-urlencode 'query=rate(node_disk_written_bytes_total{device=~"sda|sdb",job="node-exporter",instance=~"192.168.48.*"}[5m]) / 1024 / 1024'

# Ceph cluster fill level (authoritative capacity metric for sda drives)
curl -s 'http://localhost:9090/api/v1/query' \
  --data-urlencode 'query=ceph_cluster_total_used_bytes / ceph_cluster_total_bytes * 100'
```

### Step 4 — NVMe SMART (all nodes)

These metrics are available after ArgoCD syncs the node-exporter DaemonSet with `--collector.nvme`. Covers all 4 cluster nodes (mc1/mc2/mc3 at 192.168.48.2–4 and the 4th node at 192.168.48.5) AND Jaskinia (192.168.50.8).

```bash
# Check which nodes expose NVMe SMART
for metric in node_nvme_percentage_used_ratio node_nvme_available_spare_ratio \
              node_nvme_media_errors_total node_nvme_temperature_celsius \
              node_nvme_power_on_hours_total node_nvme_unsafe_shutdowns_total; do
  echo "--- $metric ---"
  curl -s 'http://localhost:9090/api/v1/query' --data-urlencode "query=$metric" \
    | python3 -c "import sys,json; [print(f'  {r[\"metric\"].get(\"instance\")}  {r[\"metric\"].get(\"device\")}  {r[\"value\"][1]}') for r in json.load(sys.stdin)[\"data\"][\"result\"]]"
done
```

### Step 5 — SATA/NVMe SMART via smartmon-exporter

The `smartmon-exporter` DaemonSet runs `smartctl -a` on drives and exposes `smartctl_device_*` metrics scraped by Prometheus. Configured devices on mc1/mc2/mc3: `/dev/sda`, `/dev/sdb`, `/dev/nvme0n1`. On nodes where a device doesn't exist, smartctl skips it gracefully.

```bash
# SATA health (1=PASSED, 0=FAILED) — mc1 is sda or sdb depending on boot, mc2/mc3 use sda
curl -s 'http://localhost:9090/api/v1/query' \
  --data-urlencode 'query=smartctl_device_smart_status{device=~"sda|sdb"}' \
  | python3 -c "import sys,json; d=json.load(sys.stdin); [print(f'  {r[\"metric\"].get(\"node\",r[\"metric\"].get(\"instance\"))}  {r[\"metric\"][\"device\"]}  healthy={r[\"value\"][1]}') for r in d['data']['result']]"

# SATA temperature (Celsius)
curl -s 'http://localhost:9090/api/v1/query' \
  --data-urlencode 'query=smartctl_device_temperature{device=~"sda|sdb"}' \
  | python3 -c "import sys,json; d=json.load(sys.stdin); [print(f'  {r[\"metric\"].get(\"node\",r[\"metric\"].get(\"instance\"))}  {r[\"metric\"][\"device\"]}  temp={r[\"value\"][1]}°C') for r in d['data']['result']]"

# SATA wear — the Samsung PM883 (all three nodes since 2026-12-04) uses attribute 177 "Wear_Leveling_Count"; the PM883's raw 177 is an erase count, not wear.
# Use attribute_value_type="value" (normalized 0-100 = % remaining).
# TRAP: label is "attribute_value_type", NOT "value_type" — value_type="raw" returns no data.
# smartctl_device_percentage_used is NVMe-only and returns NO DATA for SATA drives.
curl -s 'http://localhost:9090/api/v1/query' \
  --data-urlencode 'query=100 - smartctl_device_attribute{device=~"sda|sdb", attribute_name=~"Percent_Lifetime_Remain|Wear_Leveling_Count", attribute_value_type="value"}' \
  | python3 -c "import sys,json; d=json.load(sys.stdin); [print(f'  {r[\"metric\"].get(\"node\",r[\"metric\"].get(\"instance\"))}  wear%={r[\"value\"][1]}') for r in d['data']['result']]"

# NVMe health and wear (ADATA SX8200PNP on mc1/mc2/mc3)
curl -s 'http://localhost:9090/api/v1/query' \
  --data-urlencode 'query=smartctl_device_smart_status{device="nvme0n1"}' \
  | python3 -c "import sys,json; d=json.load(sys.stdin); [print(f'  {r[\"metric\"].get(\"node\",r[\"metric\"].get(\"instance\"))}  healthy={r[\"value\"][1]}') for r in d['data']['result']]"

curl -s 'http://localhost:9090/api/v1/query' \
  --data-urlencode 'query=smartctl_device_percentage_used{device="nvme0n1"}' \
  | python3 -c "import sys,json; d=json.load(sys.stdin); [print(f'  {r[\"metric\"].get(\"node\",r[\"metric\"].get(\"instance\"))}  wear%={r[\"value\"][1]}') for r in d['data']['result']]"
```

Note: `smartctl_device_*` metrics include a `node` label (set via ServiceMonitor relabeling from `__meta_kubernetes_pod_node_name`) in addition to the pod IP `instance` label.

### Step 6 — 7-day growth trend (for nodes near threshold)

```bash
WEEK_AGO=$(date -d '7 days ago' +%s)
# Replace instance value as needed
curl -s "http://localhost:9090/api/v1/query?time=${WEEK_AGO}" \
  --data-urlencode 'query=(1 - node_filesystem_avail_bytes{instance="192.168.48.4:9100",mountpoint="/var"} / node_filesystem_size_bytes{instance="192.168.48.4:9100",mountpoint="/var"}) * 100'
```

## Thresholds

| Metric | Watch | Warning | Critical |
|--------|-------|---------|----------|
| NVMe `/var` usage | >50% | >70% | >85% |
| SSD busy % | >30% | >50% | >80% |
| Ceph cluster used | >60% | >75% | >85% |
| NVMe wear (`percentage_used`) | >50% | >80% | >95% |
| SATA wear (`100 -` normalized `Wear_Leveling_Count` on the PM883; `Percent_Lifetime_Remain` if an MX500 spare is ever back in) | >50% | >80% | >95% |
| NVMe temperature | >60°C | >70°C | >80°C |

## Known Gaps

None currently. smartmon-exporter covers `/dev/sda`, `/dev/sdb`, and `/dev/nvme0n1` on mc1/mc2/mc3 as of 2026-06-14.

## Gotchas

| Trap | Reality |
|------|---------|
| `smartctl_device_attribute{..., value_type="raw"}` returns no data for SATA | The correct label name is `attribute_value_type`, not `value_type`. Use `attribute_value_type="value"` for the normalized % remaining. |
| Instant query on any `smartctl_*` metric returns nothing, or only some nodes | The ServiceMonitor interval must stay under the 5m instant-query lookback. At 10m (until 2026-10-07) a series was visible only for 5 of every 10 minutes, so queries showed one random node and alert rules saw gaps. The scrape is cheap (exporter uses about 0.6 millicores and polls the disks itself every 120s); it is now 2m. Check `up` and `count_over_time(<metric>[1h])` before concluding a target is missing. |
| `smartctl_device_percentage_used` returns no data for SATA | This metric is NVMe-only. SATA wear comes from attribute 202 via `smartctl_device_attribute`. |
| The OSD id in the topology table may be assumed rather than checked | Confirm with `kubectl -n rook-ceph get pod -l ceph-osd-id=<n> -o jsonpath='{.items[0].spec.nodeName}'`: `osd.0` is mc2, `osd.1` mc1, `osd.2` mc3 (checked 2026-10-29; the table had mc2 and mc3 swapped). |
| `/var` keeps growing and the `CephNodeDiskspaceWarning` alert fires | `/var` is almost all container images (kubelet `stats/summary`: `node.runtime.imageFs`; pod ephemeral storage is under 1 GiB). `node.status.images` lists only the 50 largest, so count with `talosctl -n <ip> image list --namespace cri`. Before 2026-11-13 the kubelet ran default image GC (85/80%, no max age): 700+ images per node and `/var` held at about 85%, the `imagefs.available<15%` eviction limit. Since then `patches/all/25-kubelet.yaml.tpl` sets 70/60% and `imageMaximumGCAge: 336h` (live settings: `kubectl get --raw /api/v1/nodes/<node>/proxy/configz`). The alert is the Ceph-mixin rule, overridden in `rook-ceph/cluster/values.yaml` to fire under 20% free; the Ceph mons store data on `/var/lib/rook` on the same disk. |
| `node_disk_discards_completed_total` is 0 on `sda`, or "the weekly trim covers all disks" | The Talos scrub and trim (`FilesystemScrubConfig`, `FilesystemTrimConfig`) only act on the mounted XFS volumes on the NVMe disks. The SATA OSD disks are raw and only get TRIM from BlueStore: `bdev_enable_discard` and `bdev_async_discard_threads` (on since 2026-10-29, about 19 discards a second per disk; `bdev_async_discard` alone does nothing on Ceph 20). A zero on `sda` means discard is off. See the `ceph-osd-discard` memory. |

## Drive Identity Reference

Use `node_disk_info{device!~"rbd.*|loop.*|zram.*",job="node-exporter"}` to re-query. Key labels: `model`, `serial`, `rotational` (0=SSD, 1=HDD), `path` (contains `ata` for SATA, `nvme` for NVMe).

| Node | Device | Model | Serial | Protocol | Replaced |
|------|--------|-------|--------|----------|---------|
| mc1 (48.2) | nvme0n1 | ADATA SX8200PNP | 2Q022LANGSER | NVMe | 2026-06-14 |
| mc1 (48.2) | **sda** (sdb 2026-06-14 to 2026-10-09) | Samsung MZ7LH960HAJR-00005 (used, firmware HXT7404Q) | not recorded (read it from `node_disk_info`) | SATA | 2026-12-04 (MX500 2147E5E7AB2E removed) |
| mc2 (48.3) | nvme0n1 | ADATA SX8200PNP | 2Q0229AHA2JU | NVMe | 2026-06-14 |
| mc2 (48.3) | sda | Samsung MZ7LH960HAJR-00005 (used, firmware HXT7304Q) | not recorded (read it from `node_disk_info`) | SATA | 2026-12-04 (MX500 2147E5E7B554 removed) |
| mc3 (48.4) | nvme0n1 | ADATA SX8200PNP | 2Q02291HEGRP | NVMe | 2026-06-14 |
| mc3 (48.4) | sda | Samsung MZ7LH960HAJR-00005 (used, firmware HXT7404Q) | not recorded (read it from `node_disk_info`) | SATA | 2026-12-02 (MX500 2147E5E7B557 removed, kept as a labelled spare) |
| 192.168.48.5 | nvme0n1 | FORESEE XP1000F256G | PED265Q000146 | NVMe | (original) |

To replace an OSD disk (filter by model, wipe, purge, backfill), follow `docs/src/k8s/ceph-osd-replacement.md`.
