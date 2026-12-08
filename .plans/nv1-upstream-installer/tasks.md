# Tasks: nv1 on the upstream r39 installer

Rules for every task: work in a linked worktree; no secret values or private domain in any file; render before
committing; report each check as PASS, FAIL, NOT RUN (reason) or N/A. Merging a PR that touches `cluster/apps/**`
deploys through Argo CD and needs the owner's fresh consent with the impact statement in the task. `task talos:apply`
and any Talos upgrade are the owner's actions, each with its own consent. Read-only checks (`kubectl get/logs`,
`talosctl get`, Prometheus) are allowed.

## Phase 1: dual-layout `cdi-setup` (PR 1)

- [x] **1.1 Write the change.** In `cluster/apps/system/nvidia/resources/cdi-setup.yaml`, replace the firmware block:
      if `/host-firmware/nvidia/ga10b` exists (new layout), remove `/host-var/fw-fresh` and do not write
      `firmware_class.path`; else run today's copy, stale-file removal and redirect unchanged. Log which branch ran.
      Update the header comment (point 3) to describe both. Take the wording of the removal from upstream's
      `manifests/gpu/cdi-setup.yaml` (lines 208-215 at `ed06f82`).
      Done when: `kubectl kustomize cluster/apps/system/nvidia` renders and the diff touches only the firmware block
      and its comment.
- [x] **1.2 PR.** Impact: Argo CD restarts the `nvidia-cdi-setup` DaemonSet on nv1; the GPU is not reset, the
      running `llama-server` keeps its device. Rollback: revert. (#6640. The restart did not happen: the scripts were
      in a fixed-name ConfigMap, so only the ConfigMap changed; fixed by generating it, see plan.md "Progress".)
      Done when: the PR is open with that impact statement.
- [x] **1.3 Check after merge (read-only).** Runs after the PR that generates the scripts ConfigMap: that merge rolls
      the pod. The new pod logs the old-layout branch; `/var/fw-fresh/ga10b` still
      exists; nv1 still has `nvidia.com/gpu: 1` allocatable; `llama-server` answers a request; no GPU alert.
      Done when: each check is recorded in plan.md "Progress". Status 2026-12-08: all five checks PASS; the
      `llama-server` request was confirmed by the owner (plan.md "Progress").

## Phase 2: point nv1 at upstream (PR 2, then the owner's apply)

- [x] **2.1 Patch and test.** In `provision/talos/patches/node/nv1/20-install-image.yaml.tpl` set
      `ghcr.io/schwankner/custom-installer-jp7:${TALOS_VERSION}` and rewrite the `Why:` comment (upstream builds it, the
      plain tag moves on re-release, D3). Update `provision/talos/tests/test_render.sh` lines 48 and 54.
      Done when: the render test passes and `task talos:diff -- nv1` shows only the `installer.image` line.
      (2026-12-08: render test passes; `talos:diff` needs the cluster secrets and moves to the owner's check in 2.4.)
- [x] **2.2 Docs.** `docs/src/k8s/tuppr.md` "nv1 and the alias tag" (upstream owns the tag; the check before a bump),
      `docs/src/k8s/nv1-jetson.md` (image line 7, firmware line 10), `provision/talos/README.md` (line 182 example).
      Done when: no doc names the fork as nv1's current image.
- [x] **2.3 PR.** Impact: none on merge (`provision/talos/**` is applied by hand). Rollback: revert. (#6644)
- [x] **2.4 Owner applies nv1's config.** Install-only change, no reboot expected; check with `talos:diff` first.
      Done when: `task talos:diff -- nv1` is empty and the live `installer.image` names upstream.

  ```sh consent-gated
  task talos:diff -- nv1
  task talos:apply N=nv1
  ```

## Phase 3: the next Talos bump

- [ ] **3.1 Before the bump (read-only).** Compare upstream's plain tag with the compound release tag in its README for
      the target version; both exist and have the same digest. Record them in plan.md "Progress".
- [ ] **3.2 After the bump (read-only).** nv1 reports the target version; `talosctl get extensions` shows upstream's
      `nvidia-tegra-nvgpu` (`39.2.1-jp7-…`); `/usr/lib/firmware/nvidia/ga10b` exists; the `cdi-setup` pod logs the
      new-layout branch and `/var/fw-fresh` is gone; GPU allocatable 1; `llama-server` answers; no GPU alert.
      Done when: each check is recorded in plan.md "Progress". If the GPU is down: the rollback in plan.md.

## Phase 4: clean-up (PR 3)

- [ ] **4.1 power-mode.** Diff upstream's `manifests/gpu/power-mode.yaml` with ours on the p3767 path; adopt it only if
      that path is unchanged (D5). Keep our sync-wave annotation and namespace handling.
- [ ] **4.2 cdi-setup.** Once nv1 has run upstream's image through one bump, the old-layout branch may go; decide then
      whether to keep it as a rollback path (D4).
- [ ] **4.3 Close-out (after phase 5).** Archive the TODO item and this plan ("Archive after Ship" in `.plans/README.md`); extract what
      a later task needs into `docs/src/k8s/nv1-jetson.md`. Whether the fork stops building is the owner's decision in
      `mmalyska/talos-jetson-orin`.

## Phase 5: NVIDIA's device plugin (PR 4)

Why and the preconditions: plan.md D6. Source of the manifests: `schwankner/talos-jetson-orin` (the upstream of our fork),
`manifests/gpu/{cdi-setup,container-toolkit,device-plugin}.yaml`, pinned to one commit
(`1a7a9c3` was upstream `main` on 2026-12-08; take the newest at the time and record it). If phase 5 replaces
`cdi-setup.yaml`, task 4.2 is moot.

- [ ] **5.1 Preconditions (read-only).** Phase 3.2 is done; `talosctl -n 192.168.48.5 get extensions` lists `glibc`;
      upstream's manifests still use NVIDIA's plugin. Note the upstream commit and the image versions in plan.md
      "Progress".
      Done when: all three hold; otherwise stop and report.
- [ ] **5.2 Write the change.** In `cluster/apps/system/nvidia/`, replace `resources/cdi-setup.yaml` and
      `resources/device-plugin.yaml` with upstream's versions, add `resources/container-toolkit.yaml` and list it in
      `kustomization.yaml`. Keep what this repository adds: sync-wave annotations, the namespace from `app-config.yaml`
      (drop upstream's `Namespace` object if it duplicates it), images pinned by digest, and requests and a memory
      limit on every container (`ContainerMissingMemoryLimit`, `resource-guardrails`). Keep upstream's
      `hostNetwork: true` and `automountServiceAccountToken: false` (boot ordering). Remove the `kubelet-watchdog`
      sidecar, `resources/watchdog.sh`, `resources/watchdog.test.sh` and the `nvidia-device-plugin-watchdog` ConfigMap
      generator (D6: NVIDIA's plugin re-registers itself), and drop `terminationGracePeriodSeconds: 3` with its
      comment (it was for the custom plugin's hang). Leave the time-slicing ConfigMap at its default (one GPU). Any
      script upstream keeps in an inline ConfigMap goes into a `configMapGenerator` entry, as `cdi-setup`'s scripts
      are since 2026-12-08, so that a script change rolls its pod.
      Done when: `kubectl kustomize cluster/apps/system/nvidia` renders and `task lint:manifests -- nvidia` passes.
- [ ] **5.3 llama-server against the new spec.** Read `cluster/apps/ai/llm/server/` and the `llama-cpp-jetson` image:
      list what it expects from the old spec (`LD_LIBRARY_PATH`, `/usr/lib/aarch64-linux-gnu/nvidia`). If it sets
      either itself, plan the values change in the same PR. Ask the owner before any live test on nv1.
      Done when: the expected behaviour is written down with its source, or the values change is in the PR.
- [ ] **5.4 Docs.** `docs/src/k8s/nv1-jetson.md` "How GPU access works" and "Symptoms and recovery" (NVIDIA's plugin,
      the toolkit, the CSV driver root, no watchdog); the header comments of the new manifests name the upstream commit.
      Done when: no doc names `jetson-device-plugin`, the watchdog or `/var/run/cdi/nvidia-jetson.yaml` as current.
- [ ] **5.5 PR.** Impact: Argo CD replaces the GPU stack on nv1 (`nvidia` app, prune off: the old watchdog ConfigMap
      stays until deleted). `cdi-setup` downloads the driver root (~190 MB) and removes the old library directory and
      CDI spec; the GPU is unusable for a few minutes; `llama-server` must be restarted to get the new CDI device.
      Rollback: plan.md "Rollback", after phase 5.
      Done when: the PR is open with that impact statement and the live follow-up below.

  ```sh consent-gated
  kubectl -n llm rollout restart deploy/llama-server
  # the generated name carries a hash: find it first, then delete only that ConfigMap
  kubectl -n nvidia-system get configmap -o name | grep nvidia-device-plugin-watchdog
  kubectl -n nvidia-system delete configmap <name from the line above>
  ```

- [ ] **5.6 Check after merge (read-only).** Plugin logs `Registered device plugin for 'nvidia.com/gpu'`; nv1
      allocatable `nvidia.com/gpu: 1`; after the restart, `llama-server` logs CUDA init on the Orin and answers a
      request at normal speed; no GPU alert; no new `UnexpectedAdmissionError` pods beyond the switch itself.
      Done when: each check is recorded in plan.md "Progress".
- [ ] **5.7 Plugin restart gap (read-only, next plugin rollout).** In nv1's kubelet log (Loki, `service="kubelet"`), the
      time from the old plugin's stop to `Got registration request` is a few seconds, not ~28 s. Baseline with the
      custom plugin and a 3 s grace: about 1 s (2026-12-08, plan.md "Progress"); NVIDIA's plugin should not be slower.
      Done when: recorded in plan.md "Progress".
