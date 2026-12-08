---
status: in-progress
owner: repository owner
profile: STANDARD
topology: SOLO
base_sha: f82e3bd1e0ffb50eac8bc3e4ca4d3ce5ddb86a8e
branch: docs/nv1-plugin-gap-result
worktree: .worktrees/docs/nv1-plugin-gap-result
pr: "#6596, #6640, #6641, #6642, #6643, #6644, #6645, #6647"
started: 2026-12-04
updated: 2026-12-08
---

# nv1: move to the upstream r39 installer

## Goal

nv1 installs `ghcr.io/schwankner/custom-installer-jp7` (upstream) instead of our fork's
`ghcr.io/mmalyska/custom-installer-jp7`, with the GPU working the whole time, so the fork no longer has to build images
for nv1. Decided by the owner on 2026-12-04 (TODO item "nv1: move to the upstream r39 installer").

Added on 2026-12-08 (owner decision): once nv1 runs upstream's image, replace the custom `jetson-device-plugin` and our
CDI writer with NVIDIA's device plugin and container toolkit, as upstream did (phase 5, D6).

## Current state (read-only checks, 2026-12-04)

- nv1 runs Talos v1.14.7, kernel 6.18.65, from our fork's `custom-installer-jp7:v1.14.7`
  (`sha256:8f094e90…`), built 2026-11-26 from fork tag `v1.14.7-nvgpu39.2.1-jp7-headless`.
- Git: `provision/talos/patches/node/nv1/20-install-image.yaml.tpl` sets
  `ghcr.io/mmalyska/custom-installer-jp7:${TALOS_VERSION}` (install-only); `provision/talos/tests/test_render.sh`
  lines 48 and 54 assert the fork repository. tuppr takes the node's **live** install image and swaps only the tag
  (`docs/src/k8s/tuppr.md`, "nv1 and the alias tag"), so the live config decides the repository at the next bump.
- The fork `mmalyska/talos-jetson-orin` `main` is 15 commits behind upstream and 0 ahead: nothing of ours is unmerged.
- Upstream publishes `custom-installer-jp7` publicly (anonymous pull works). Its plain tag `v1.14.7` is the same
  digest as `v1.14.7-6.18.65-nvgpu39.2.1-jp7-2` (`sha256:ef9df12a…`), the release its README names. On 2026-11-25 the
  plain tag pointed at the `-jp7-headless` build: **upstream moves the plain tag when it re-releases**.
- **Firmware layout changed upstream** in `b19dd3c` (2026-11-26, "fix(r39): load the GA10B firmware from the default
  search path"), 3 commits after our fork's build:
  - Our image: firmware in `/usr/lib/firmware/ga10b`. Our `cluster/apps/system/nvidia/resources/cdi-setup.yaml` copies
    it to `/var/fw-fresh/ga10b` and writes `/var/fw-fresh` to `/sys/module/firmware_class/parameters/path`.
  - Upstream image: firmware in `/usr/lib/firmware/nvidia/ga10b`, the kernel's default search path. Upstream's
    `cdi-setup.yaml` copies nothing and deletes `/var/fw-fresh` (left over, it would shadow the image's firmware).
  - Neither manifest works with the other image. Argo CD applies a manifest at merge, tuppr installs the image at the
    next Talos bump, so for days or weeks the running manifest must handle **both** layouts.
- Upstream's `power-mode.yaml` adds board profiles (AGX Orin); for the Orin NX (`p3767`) it keeps the same table.
- Board firmware: upstream's r39 image is tested on QSPI r39.2.0 and r39.2.2 (upstream `docs/jetpack7.md`). nv1 needs
  no reflash for this change.

## Decisions

- D1 **Dual-layout `cdi-setup` first, on the current image.** If `/usr/lib/firmware/nvidia/ga10b` exists on the host,
  take upstream's path (no copy, remove `/var/fw-fresh`, leave `firmware_class.path` empty); otherwise keep today's
  copy and redirect. Merged and checked on the fork image before anything else changes.
- D2 **Switch the repository through the live config, not a manual upgrade.** Change the patch, then the owner applies
  nv1's config (install-only, no reboot). tuppr installs upstream's image at the next Talos bump. No out-of-band
  `talosctl upgrade` at the same version.
- D3 **Accept the moving plain tag, check it before each bump.** tuppr needs the plain tag. Before a Talos bump, compare
  upstream's plain tag with the compound release tag its README names; the bump is the only time nv1 pulls.
- D4 **Keep the fork's packages until nv1 has run upstream's image through one bump.** They are the rollback target.
  Stopping the fork's builds is a separate decision in `mmalyska/talos-jetson-orin`, not part of this plan.
- D5 `power-mode.yaml`: take upstream's version only if the diff stays a no-op for p3767 (task 4.1); otherwise leave it.
- D6 **NVIDIA's device plugin after phase 3** (owner, 2026-12-08). Upstream dropped `jetson-device-plugin` on
  2026-12-04 (`3c02a1f`, its PR #99) for `nvcr.io/nvidia/k8s-device-plugin` in Tegra CSV mode plus
  `nvidia-container-toolkit` for the CDI hook. Reasons here:
  - The custom plugin hangs on SIGTERM: `GracefulStop()` waits for `ListAndWatch`, which never returns. Each plugin
    rollout left the GPU unusable for the whole grace period; on 2026-12-08 that was 28 s and left 92 failed
    `llama-server` pods (`UnexpectedAdmissionError`). Mitigated in #6638 (grace 3 s, descheduler `failed-pods` profile).
  - Its source is gone upstream and its image `ghcr.io/schwankner/jetson-device-plugin:v1.0.0` is not rebuilt by any
    CI. A fix would mean building our own image, against the goal of this plan.
  - NVIDIA's plugin v0.20.2 stops with `server.Stop()` and its `ListAndWatch` returns on stop
    (`internal/plugin/server.go`); it watches the kubelet socket directory and re-registers by itself
    (`cmd/nvidia-device-plugin/main.go`), so the `kubelet-watchdog` sidecar can go.

  It needs the siderolabs `glibc` extension on the host for `nvidia-cdi-hook` and `/sbin/ldconfig`. Upstream's r39
  image has it; our fork's image (on nv1 today) does not: `talosctl get extensions` lists only
  `kernel-modules-clang`, `nvidia-tegra-nvgpu` and `nvidia-firmware-ext` (2026-12-08). Hence after phase 3, never
  before.

## Rollback

- Before phase 3: revert the PR in question; the image has not changed.
- After phase 3 (nv1 on upstream's image): point the patch back at `ghcr.io/mmalyska/custom-installer-jp7`, apply nv1's
  config and run a Talos upgrade to a fork tag that exists. The fork has `v1.14.7`; for a newer Talos version the fork
  must build it first. The dual-layout `cdi-setup` handles either image, so no manifest change is needed.
- After phase 5 (NVIDIA's plugin): revert the phase 5 PR **before** any move back to the fork's image, which has no
  glibc. Running GPU pods keep their old injection until restarted, so restart `llama-server` after the revert syncs.

## Risks

- GPU down if the firmware is not found (PMU does not boot): covered by D1 and the checks in 1.3 and 3.2;
  `llama-server` is the only GPU user and alerts after 10 minutes.
- Upstream re-points the plain tag to a build that does not work here: D3, and D4 keeps a rollback.
- The nv1 first-boot quirks from earlier upgrades (stale UKI, `kexec` failure) are tuppr/Talos behaviour, not image
  behaviour; the 2026-11-29 run needed no manual step (`docs/src/k8s/tuppr.md`, "The third Talos upgrade").
- Phase 5 changes how every GPU container gets its libraries: the old spec set `LD_LIBRARY_PATH`, NVIDIA's uses the
  `update-ldcache` hook. Upstream tested Ollama and vLLM this way, not our `llama-cpp-jetson` image; task 5.3 checks it.
- Phase 5 switches the GPU stack while `llama-server` runs: the new driver root is a ~190 MB download, and GPU pods
  started before the switch keep the old CDI device until restarted. Expect a few minutes without the GPU.

## Progress

- 2026-12-04: plan written (draft), waiting for the owner's review.
- 2026-12-07: phase 1 started on `fix/nvidia-cdi-setup-dual-layout`. Task 1.1 done: `cdi-setup` takes the new-layout
  branch when `/usr/lib/firmware/nvidia/ga10b` exists, otherwise today's copy and redirect; each branch logs its name.
  Checks: `kubectl kustomize` PASS; `task lint:manifests -- nvidia` PASS (render, kubeconform, promtool, rule tests);
  `task lint:all` no finding for the file; `sh -n` PASS; firmware block run in a sandbox for both layouts PASS (old:
  copy, stale file removed, path written; new: `/var/fw-fresh` removed, path not written). Live before the change: the
  pod logs the redirect, nv1 allocatable `nvidia.com/gpu: 1`. Found for phase 4: upstream's `cdi-setup.yaml` (at
  `ed06f82`) also mounts `/var/lib/nvidia-tegra-libs/nv_tegra_release` at `/etc/nv_tegra_release` in the CDI spec;
  not taken here (outside the firmware block), compare it in 4.1/4.2.
- 2026-12-08: phase 5 and D6 added (NVIDIA's device plugin), after the 2026-12-08 plugin-rollout incident (#6637, #6638).
- 2026-12-08: #6640 merged (task 1.2) and synced, but the pod did not restart. `nvidia-cdi-setup-scripts` had a fixed
  name, so Argo CD updated only the ConfigMap and the pod from 2026-11-21 kept the old script: its log has the
  `firmware_class.path` redirect line and no `firmware: old layout` line. No harm on the fork image (both scripts do
  the same there), but task 1.3 and phase 3 wait for the new script to run. Fix: the two scripts moved to
  `resources/cdi-setup-restore-libs.sh` and `resources/cdi-setup-writer.sh`, generated by `configMapGenerator` (hash
  suffix, as `watchdog.sh` and `gpu-exporter.sh`); merging it rolls the DaemonSet once.
- 2026-12-08: #6641 merged; Argo CD rolled `nvidia-cdi-setup` at 15:00:14 (pod `nvidia-cdi-setup-khrlp`, ConfigMap
  `nvidia-cdi-setup-scripts-7b896htk66`). Task 1.3, read-only:
  - Old-layout branch: PASS. Log: `firmware: old layout (/host-firmware/ga10b), copy to /var/fw-fresh`, the
    `firmware_class.path` redirect, `CDI spec written` (33 device nodes), watch loop.
  - `/var/fw-fresh/ga10b` exists: PASS, from the log. The copy runs `cmp` per file and logged no `updating` line, so
    every file is present and identical. Not listed directly: `talosctl` has no Read API here.
  - nv1 allocatable `nvidia.com/gpu: 1`: PASS.
  - No GPU alert: PASS (only `Watchdog` active).
  - `llama-server` answers a request: OPEN. The `llm` NetworkPolicy blocks the dev workspace. The pod (not restarted,
    keeps its device) is Ready since 08:37 with `/health` passing and scraped (`up` 1), but there was no traffic after
    the rollout (`llamacpp:n_decode_total` +0 in 30 min). One request from an allowed client closes the check.
  - The old fixed-name `nvidia-cdi-setup-scripts` ConfigMap is left over (prune off) and keeps the `nvidia` app
    OutOfSync until the owner deletes it.
- 2026-12-08: task 1.3 closed. The owner confirmed `llama-server` answers after the rollout; Prometheus agrees
  (`llamacpp:n_decode_total` +1082 in 30 min, `jetson_gpu_load_ratio` up to 0.999). Phase 1 done; phase 2 is next.
- 2026-12-08: phase 2 started on `feat/nv1-upstream-installer-image`. D3 check: upstream's `:v1.14.7` is
  `sha256:174b14f2...`, the same image as `:v1.14.7-6.18.65-nvgpu39.2.1-jp7-3`, the release upstream's README names
  (`-jp7-headless` and `-jp7-2` are other images). Task 2.1: the patch names `ghcr.io/schwankner/custom-installer-jp7`,
  the render test follows; `check-patches` ok, `tests/run.sh` 0 failed (render 173 tests), `task talos:check` PASS
  after `task talos:config-map`. `task talos:generate` / `talos:diff` NOT RUN: they need the cluster secrets in the
  environment, which this workspace does not read; the owner runs them in task 2.4. Task 2.2: tuppr runbook section
  rewritten (upstream owns the alias, the digest check before a bump), `nv1-jetson.md`, `provision/talos/README.md`,
  the `cluster-reference` skill and the tuppr memory note name upstream for git and the fork's build as what nv1
  still runs and the rollback target.
- 2026-12-08: task 2.4 done, phase 2 done. #6644 merged; the owner ran `task talos:diff -- nv1` (only `installer.image`,
  `ghcr.io/mmalyska/...` to `ghcr.io/schwankner/custom-installer-jp7:v1.14.7`), then `task talos:apply N=nv1` ("Applied
  configuration without a reboot", health gate OK), then `task talos:diff -- nv1`: no differences, running v1.14.7.
  Read-only after: nv1 booted 2026-11-29 (no reboot), Ready, `nvidia.com/gpu: 1`, `llama-server` Running, only
  `Watchdog` active. nv1 still runs the fork's build; the next Talos bump installs upstream's (phase 3, check 3.1 first).
- 2026-12-08: baseline for task 5.7, with the custom `jetson-device-plugin` and `terminationGracePeriodSeconds: 3`
  (#6638). The first plugin rollout since then (#6646, which put `cdi-setup`, `device-plugin` and `power-mode` on the
  host network without a service account token, as upstream does) left about 1 s without a plugin: nv1's kubelet log
  has `ListAndWatch ended unexpectedly` at 16:35:58 and `Got registration request` at 16:35:59 UTC, with no admission
  denials. With the default 30 s grace the gap was 28 s (08:36:50 to 08:37:18, 260 denials). The boot-ordering effect
  of #6646 shows only at nv1's next reboot (phase 3).
