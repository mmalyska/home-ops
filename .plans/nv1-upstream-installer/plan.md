---
status: draft
owner: repository owner
profile: STANDARD
topology: SOLO
base_sha: f82e3bd1e0ffb50eac8bc3e4ca4d3ce5ddb86a8e
branch: docs/nv1-upstream-installer-plan
worktree: .worktrees/docs/nv1-upstream-installer-plan
pr: not-opened
started: 2026-12-04
updated: 2026-12-04
---

# nv1: move to the upstream r39 installer

## Goal

nv1 installs `ghcr.io/schwankner/custom-installer-jp7` (upstream) instead of our fork's
`ghcr.io/mmalyska/custom-installer-jp7`, with the GPU working the whole time, so the fork no longer has to build images
for nv1. Decided by the owner on 2026-12-04 (TODO item "nv1: move to the upstream r39 installer").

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

## Rollback

- Before phase 3: revert the PR in question; the image has not changed.
- After phase 3 (nv1 on upstream's image): point the patch back at `ghcr.io/mmalyska/custom-installer-jp7`, apply nv1's
  config and run a Talos upgrade to a fork tag that exists. The fork has `v1.14.7`; for a newer Talos version the fork
  must build it first. The dual-layout `cdi-setup` handles either image, so no manifest change is needed.

## Risks

- GPU down if the firmware is not found (PMU does not boot): covered by D1 and the checks in 1.3 and 3.2;
  `llama-server` is the only GPU user and alerts after 10 minutes.
- Upstream re-points the plain tag to a build that does not work here: D3, and D4 keeps a rollback.
- The nv1 first-boot quirks from earlier upgrades (stale UKI, `kexec` failure) are tuppr/Talos behaviour, not image
  behaviour; the 2026-11-29 run needed no manual step (`docs/src/k8s/tuppr.md`, "The third Talos upgrade").

## Progress

- 2026-12-04: plan written (draft), waiting for the owner's review.
