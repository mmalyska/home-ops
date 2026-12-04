# Tasks: nv1 on the upstream r39 installer

Rules for every task: work in a linked worktree; no secret values or private domain in any file; render before
committing; report each check as PASS, FAIL, NOT RUN (reason) or N/A. Merging a PR that touches `cluster/apps/**`
deploys through Argo CD and needs the owner's fresh consent with the impact statement in the task. `task talos:apply`
and any Talos upgrade are the owner's actions, each with its own consent. Read-only checks (`kubectl get/logs`,
`talosctl get`, Prometheus) are allowed.

## Phase 1: dual-layout `cdi-setup` (PR 1)

- [ ] **1.1 Write the change.** In `cluster/apps/system/nvidia/resources/cdi-setup.yaml`, replace the firmware block:
      if `/host-firmware/nvidia/ga10b` exists (new layout), remove `/host-var/fw-fresh` and do not write
      `firmware_class.path`; else run today's copy, stale-file removal and redirect unchanged. Log which branch ran.
      Update the header comment (point 3) to describe both. Take the wording of the removal from upstream's
      `manifests/gpu/cdi-setup.yaml` (lines 208-215 at `ed06f82`).
      Done when: `kubectl kustomize cluster/apps/system/nvidia` renders and the diff touches only the firmware block
      and its comment.
- [ ] **1.2 PR.** Impact: Argo CD restarts the `nvidia-cdi-setup` DaemonSet on nv1; the GPU is not reset, the
      running `llama-server` keeps its device. Rollback: revert.
      Done when: the PR is open with that impact statement.
- [ ] **1.3 Check after merge (read-only).** The new pod logs the old-layout branch; `/var/fw-fresh/ga10b` still
      exists; nv1 still has `nvidia.com/gpu: 1` allocatable; `llama-server` answers a request; no GPU alert.
      Done when: each check is recorded in plan.md "Progress".

## Phase 2: point nv1 at upstream (PR 2, then the owner's apply)

- [ ] **2.1 Patch and test.** In `provision/talos/patches/node/nv1/20-install-image.yaml.tpl` set
      `ghcr.io/schwankner/custom-installer-jp7:${TALOS_VERSION}` and rewrite the `Why:` comment (upstream builds it, the
      plain tag moves on re-release, D3). Update `provision/talos/tests/test_render.sh` lines 48 and 54.
      Done when: the render test passes and `task talos:diff -- nv1` shows only the `installer.image` line.
- [ ] **2.2 Docs.** `docs/src/k8s/tuppr.md` "nv1 and the alias tag" (upstream owns the tag; the check before a bump),
      `docs/src/k8s/nv1-jetson.md` (image line 7, firmware line 10), `provision/talos/README.md` (line 182 example).
      Done when: no doc names the fork as nv1's current image.
- [ ] **2.3 PR.** Impact: none on merge (`provision/talos/**` is applied by hand). Rollback: revert.
- [ ] **2.4 Owner applies nv1's config.** Install-only change, no reboot expected; check with `talos:diff` first.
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
- [ ] **4.3 Close-out.** Archive the TODO item and this plan ("Archive after Ship" in `.plans/README.md`); extract what
      a later task needs into `docs/src/k8s/nv1-jetson.md`. Whether the fork stops building is the owner's decision in
      `mmalyska/talos-jetson-orin`.
