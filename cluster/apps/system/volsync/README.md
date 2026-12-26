# How to recover from backup

1. Create PVC

```yml
kind: PersistentVolumeClaim
apiVersion: v1
metadata:
  name: jellyfin-config
  namespace: jellyfin
spec:
accessModes:
  - ReadWriteOnce
resources:
  requests:
  storage: 3Gi
```

2. Enable restore

```yml
---
apiVersion: volsync.backube/v1alpha1
kind: ReplicationDestination
metadata:
  name: jellyfin-dest
  namespace: jellyfin
spec:
  trigger:
    manual: restore-once
  restic:
    repository: jellyfin-restic-secret
    destinationPVC: jellyfin-config
    copyMethod: Direct
    moverSecurityContext:
      runAsUser: 1001
      runAsGroup: 1001
      fsGroup: 1001
```

# A backup stopped: VolumeSnapshot stuck in deletion

The alert `VolSyncVolumeOutOfSync` (one hour out of sync) is the sign. It happened on 2026-10-26 (`music-assistant`,
11 days without a backup) and 2026-11-02 (`coder-mmalyska-devops`).

Cause: VolSync snapshots the PVC, then waits for the snapshot to be deleted before the next run ("snap is being deleted
-- need to wait" in the `volsync` pod log, every minute). The ceph-csi provisioner adds the finalizer
`provisioner.storage.kubernetes.io/volumesnapshot-as-source-protection` while it clones the snapshot and removes it
afterwards. When the removal races with another update of the VolumeSnapshot it logs `Failed to remove snapshot
finalizer ... the object has been modified` (a warning, about 9 seconds after the snapshot is created) and does not
retry, so the finalizer stays. This happened 12 times in 30 days.

Upstream fixed this in csi-provisioner v6.3.0 (issue kubernetes-csi/external-provisioner#1507, PR #1519): a
`SnapshotFinalizerController` sweeps for orphaned finalizers and removes them. It has cleaned every conflict since
2026-11-06 (24 of 24 to 2026-12-04; the log line is `SnapshotFinalizerProtection: removed orphaned finalizer from
snapshot`). Until 2026-11-29 the rbd provisioner cleared its own conflicts about 90 seconds after the warning. Since the
pods were recreated by the Talos upgrade that day, the **cephfs** provisioner (`rook-ceph.cephfs.csi.ceph.com-ctrlplugin`)
clears the rbd snapshots, about 3 minutes 40 seconds after the warning, and the rbd provisioner has removed none, although
it holds its leader lease and logs `Started SnapshotFinalizerProtection controller` (Loki, checked 2026-12-04). Why is not
known; the finalizer name is not driver-specific, so either sweeper can remove it. The two stuck snapshots came before
that. Both conflicts were on the same provisioner pod
(`...ctrlplugin-84bf789b4c-b5w5g`, csi-provisioner v6.3.0, started 2026-10-21 11:39 UTC), and it did not clear either
snapshot in 11 days, while every pod started since the Talos drain on 2026-11-06 14:50 UTC logs `Starting
SnapshotFinalizerProtection controller` and clears a conflict in about 90 seconds. Whether that old pod started the
controller is not known: its startup is older than Loki's retention (about a month, the oldest `rook-ceph` log is from
2026-10-23). Missing RBAC is ruled out (checked 2026-11-24): the provisioner's ClusterRole
`rook-ceph-rbd-csi-ceph-com-ctrlplugin-cr` allows `get`, `list`, `watch` and `update` on `volumesnapshots`, which the sweeper
needs, and ArgoCD last wrote that role on 2026-10-03, before the old pod started on 2026-10-21. (ceph-csi-operator v1.0.4
did not grant `update` there; v1.1.0 does.) Why the old pod did not clear the snapshots is not known. So a stuck
snapshot should be rare; the cleanup CronJob below handles the ones the sweeper misses. If one appears, check which provisioner
pods (rbd and cephfs) log `Starting SnapshotFinalizerProtection controller` and which one logged the last removal (read it before Loki drops it) and that the ClusterRole still
allows `update` on `volumesnapshots`
(`kubectl get clusterrole rook-ceph-rbd-csi-ceph-com-ctrlplugin-cr -o json | jq '.rules[] | select(.resources | index("volumesnapshots"))'`).

On 2026-12-24 the sweeper was not running at all. At about 02:00 UTC the network switch that all nodes share installed
a firmware update and restarted, and every node's link went down twice. etcd lost its leader and the API servers were
unreachable from 02:02 to 02:08. Both csi-provisioner containers restarted at 02:03, while the API server was still
down, and got their leader lease only at 02:07 and 02:08 after several retries. This time neither logged `Starting
SnapshotFinalizerProtection controller`, only the provisioner and CloningProtection controllers. The same rbd pod had
started the sweeper on 2026-12-20, when it got its lease at once. The conflicts at 06:00 and 06:17 then left 3
snapshots stuck, and one more at 18:00. Backups of those volumes stopped for over 13 hours until `VolSyncVolumeOutOfSync`
fired. Why the sweeper did not start is not known. The startup that went wrong is the only difference seen.

Since then the CronJob `volsync-snapshot-finalizer-cleanup` (namespace `volsync`, every 15 minutes,
`templates/snapshot-finalizer-cleanup.yaml`) applies the fix below on its own. It releases a `volsync-` snapshot that
has been in deletion for 15 minutes, has the provisioner finalizer as its only finalizer and is not the data source of
any PVC. It logs `released <namespace>/<name>` for each one
(`{namespace="volsync"} |= "released"` in Loki). A `volsync-` snapshot stuck for over an hour that it may not
release (another finalizer, or a PVC uses it) makes the run fail with a `BLOCKED:` line, and `KubeCronJobLastRunFailed`
fires. That case, and a stuck snapshot while the CronJob is not running, still need the manual steps.

Two Loki alerts (`cluster/apps/system/loki/templates/rules-ceph-csi.yaml`) report the provisioner side, and both resolve by
themselves after 1 hour:

- `CSIProvisionerSnapshotSweeperNotStarted`: a csi-provisioner became leader but did not start its sweeper, as on
  2026-12-24 (no `Starting SnapshotFinalizerProtection controller` line). Delete that pod so its Deployment starts a new
  one, and check that the new pod logs the line.
- `VolSyncSnapshotReleasedByCleanup`: the CronJob had to release a snapshot, so the sweeper missed it although it may be
  running. Check which provisioner logged the last `removed orphaned finalizer`.

Check:

```sh
kubectl get volumesnapshot -A -o json | jq -r '.items[] | select(.metadata.deletionTimestamp != null) | "\(.metadata.namespace)/\(.metadata.name) since \(.metadata.deletionTimestamp)"'
kubectl -n <namespace> get volumesnapshotcontent | grep <snapshot-name>   # the content is already gone in this case
```

Fix, only when the snapshot has a `deletionTimestamp` older than an hour, its only finalizer is the provisioner one and
no PVC uses it. It changes the cluster, so ask the owner first:

```sh consent-gated
kubectl -n <namespace> patch volumesnapshot <snapshot-name> --type=merge -p '{"metadata":{"finalizers":null}}'
```

VolSync then starts a new sync on its own. The same stuck snapshot keeps the tuppr "VolSync idle" health check waiting
(it times out after 1 hour), so clear it before a Talos upgrade run.

To see what the CronJob would release, without changing anything, run its script with `DRY_RUN=true` (it then prints
`would release ...`). Your kubeconfig needs only read access for this:

```sh
helm dependency build cluster/apps/system/volsync
helm template volsync cluster/apps/system/volsync -n volsync \
  | yq 'select(.metadata.name == "volsync-snapshot-finalizer-cleanup" and .kind == "CronJob") | .spec.jobTemplate.spec.template.spec.containers[0].args[0]' > /tmp/cleanup.sh
FINALIZER=provisioner.storage.kubernetes.io/volumesnapshot-as-source-protection MIN_AGE_SECONDS=900 \
  BLOCKED_AGE_SECONDS=3600 DRY_RUN=true bash /tmp/cleanup.sh
```
