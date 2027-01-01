---
status: draft
owner: repository owner
profile: STANDARD
topology: SOLO
base_sha: 8c849109da56ad9a23b80eb1e0c7facf9485a31c
branch: docs/talos-1-15-upgrade
worktree: .worktrees/docs/talos-1-15-upgrade
pr: not-opened
started: 2027-01-01
updated: 2027-01-01
---

# Talos v1.15.0 upgrade

## Goal

All four nodes run Talos v1.15.0. The configuration in `provision/talos/` is rendered with the v1.15 contract and
matches the live nodes, and the v1.15 features worth having here are in use. The work is split into three phases:

1. **Pre**: changes that are needed for v1.15 or that do not need v1.15. Each one is valid on v1.14 nodes.
2. **Upgrade**: the version bump and the tuppr run.
3. **Post**: changes that only a v1.15 node accepts (new documents and fields), and the contract bump.

## Current state (checked read-only on 2027-01-01)

- The nodes run Talos v1.14.8 (kernel 6.18.67) and kubelet v1.36.8. The v1.14.9 bump (#6878) was reverted in #6931
  because nv1 has no installer for it. The owner holds Talos bumps until upstream publishes an nv1 image for v1.14.9
  or v1.15.0.
- Renovate PR #6885 bumps `TALOS_VERSION` (`.taskfiles/talos/Taskfile.yaml`) and the TalosUpgrade target
  (`cluster/apps/system/tuppr/templates/talosupgrade.yaml`). **Its release notes are for v1.16.0-alpha.0**
  (wrong changelog anchor). Read the real ones on the v1.15.0 GitHub release.
- The nv1 installer `ghcr.io/schwankner/custom-installer-jp7` has `v1.14.8`. `v1.14.9` and `v1.15.0` return 404.
  Upstream has only test builds for Linux 7.3 (`v1.15.0-beta.0-7.3.1-…-linux73test`). A missing image parks the whole
  tuppr run at `PrePullFailed`, mc1 to mc3 included (`docs/src/k8s/tuppr.md`).
- The image factory schematics for the control plane (`a586a511…`) and the default worker image (`185266dd…`) exist for v1.15.0.
- tuppr 0.5.18 is deployed. tuppr `main` builds against `siderolabs/talos/pkg/machinery v1.15.0`.
- `talos:check-client` requires a talosctl client at least as new as `TALOS_VERSION`. The dev-workspace runs talosctl
  1.14.7. The image repository (`mmalyska/containers`, `apps/dev-workstation/mise.toml`) already pins 1.15.0, so a newer
  image has to reach the workspace.
- `provision/talos/scripts/lib.sh` pins `TALOS_CONTRACT=v1.14`.
- Talos v1.15 supports Kubernetes 1.33 and newer, and upgrades from Talos 1.13.0 and newer. No Kubernetes change is needed.

## v1.15 changes checked against this repository

| v1.15 change | Here | Phase |
| --- | --- | --- |
| containerd config version 4: top-level `[metrics]`, `[grpc]`, `[ttrpc]`, `[debug]` move into plugin blocks, unknown keys are ignored silently | `all/40-cri-customization.yaml` sets only CRI plugin keys under `io.containerd.grpc.v1.cri` | Pre: confirm that those keys take effect today (config v3 moved most of them to `io.containerd.cri.v1.*`) |
| containerd syncs each unpacked layer to disk (`sync_fs`) | etcd, the Ceph mons and the images share the NVMe | Pre: baseline. Post: compare |
| `ExtensionServiceConfig` mount paths must be clean, and the service must declare `depends: configuration` | nut-client: `/usr/local/etc/nut/upsmon.conf`; the extension declares `configuration: true` | Nothing to do (recorded in T1.1) |
| `.cluster.etcd` deprecated in favour of `EtcdCAConfig` and `EtcdMemberConfig`, which cannot be combined with it | `controlplane/10-etcd-metrics.yaml` uses `cluster.etcd.extraArgs` | Post, together with the contract bump |
| etcd config changes apply without a reboot (restarted per node, not coordinated) | header of `controlplane/10-etcd-metrics.yaml` says `Apply: reboot` | Post |
| kubelet image GC defaults 75/65 | we set 70/60 in `all/25-kubelet.yaml.tpl` | Nothing to do |
| IPVS modules no longer loaded | kube-proxy disabled | N/A |
| SELinux denies pods access to `/etc/kubernetes` | no hostPath to it | N/A |
| CRI starts only once `STATE`, `EPHEMERAL` and the TPM-encrypted volumes are ready | only the `EPHEMERAL` VolumeConfig, no user volumes | Check after the upgrade |
| The v1.15 contract base adds `DiskSMARTConfig`, `WorkloadResourceConfig` (`reserved.memory`), KubePrism `readinessCheck`, `trustdCheckExtKeyUsage` for workers, and the etcd documents | base from `talosctl gen config` | Post: the contract bump brings them, review each |
| New: SMART status, trim chunking, `hostDNS.logLevel`, redacted reads for `os:reader`, `talosctl df` | — | Post |

## Decisions

- D1 **Gate on nv1's image.** The upgrade phase starts only when upstream publishes `custom-installer-jp7:v1.15.0`, the
  release its README names for Talos v1.15.0 on Linux 7.3, with the plain tag and the compound tag on the same digest
  (D3 of `.plans/nv1-upstream-installer`). If upstream publishes v1.14.9 first, that bump comes first and this plan waits.
  Whether to go straight to v1.15.0 is the owner's choice when the images appear.
- D2 **Go through Renovate's PR.** #6885, or the PR that replaces it, is the upgrade PR. The plan adds nothing to it
  except a correct impact statement. If its release notes are still wrong, say so in a PR comment.
- D3 **Keep the v1.14 contract through the upgrade.** The contract is bumped only once every node runs v1.15 (a v1.15
  base may contain documents a v1.14 node rejects). The bump is its own PR, and the README procedure applies: render
  before and after, compare with `scripts/normalize.sh`.
- D4 **Take the base defaults that the v1.15 contract adds, one decision each** (T3.2). Default: keep `DiskSMARTConfig`,
  KubePrism `readinessCheck` and `trustdCheckExtKeyUsage`, because they are wanted anyway (T3.3 to T3.5), and keep
  `WorkloadResourceConfig` with only `reserved.memory` (the same value the kubelet uses today). Anything else the base adds
  is deleted by a patch until the owner decides.
- D5 **Move etcd to the new documents with the contract bump.** `10-etcd-metrics.yaml` becomes an `EtcdMemberConfig`
  patch with the same `listen-metrics-urls`. The CA goes into `EtcdCAConfig` from the existing secrets bundle, not a new
  CA. `scripts/pki-parity.sh` must pass.
- D6 **Nothing in pre needs v1.15 on the nodes.** A pre task that needs a new document or field moves to post.
- D7 **Out of scope, recorded in `.plans/TODO.md` at close-out:** on-demand kernel module loading on nv1,
  `StaticEndpointsConfig`, `EthernetConfig` selectors and flow control, `talosctl rotate-ca` to P-384 or post-quantum keys,
  `CPUScalingConfig`, `SeccompProfileConfig`, SELinux categories.

## Risks and rollback

- **nv1 on Linux 7.3.** The nvgpu modules are tied to the kernel's ABI. If nv1 has no GPU after the upgrade, follow the
  GPU rollback in `.plans/nv1-upstream-installer/plan.md`. Rolling the node back is `talosctl rollback` (the owner's action).
- **A control-plane node fails to come back.** tuppr stops at the health gate. etcd keeps quorum with two of three.
  Rollback is `talosctl rollback -n <node>` (the owner's action). The talos-backup etcd snapshot from before the run is
  the last resort.
- **The dev-workspace runs on mc1** (checked 2027-01-01). Its node's reboot ends SSH sessions. Push all work before the
  window.
- **`sync_fs` adds I/O on image pulls.** If etcd fsync latency gets worse after the upgrade, the CRI patch in the release
  notes turns it off (a post decision, T3.8).

## Progress

- 2027-01-01: plan written, status draft.
