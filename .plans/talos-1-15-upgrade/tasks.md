# Tasks: Talos v1.15 upgrade

`<target>` is the 1.15.x version of Renovate's upgrade PR when the gate passes (D2).

Rules for every task: work in a linked worktree; no secret values or private domain in any file; render before
committing (`task talos:generate`, `provision/talos/tests/run.sh`, `provision/talos/scripts/check-patches.sh`); report
each check as PASS, FAIL, NOT RUN (reason) or N/A. `provision/talos/**` is applied by hand: `task talos:apply` is the
owner's action, with consent for each node. Merging a PR that touches `cluster/apps/**` deploys through Argo CD and needs
the owner's fresh consent with the task's impact statement. Read-only checks (`kubectl get/logs`, `talosctl get/logs`,
Prometheus, Loki) are allowed. Record results in plan.md "Progress".

## Phase 1: Pre (valid on v1.14 nodes)

- [x] **1.1 Record the checks already done.** The nut-client `ExtensionServiceConfig` mount path is clean and the
      extension declares `depends: configuration: true`. No hostPath to `/etc/kubernetes` in `cluster/` or `charts/`.
      No IPVS use. No `.cluster.extraManifests`.
      Done when: plan.md "Progress" lists each one with the command or file that shows it.
- [x] **1.2 Let the talos tasks accept a newer client (PR, before the client update).** `check-client` accepts a
      client at least as new as `TALOS_VERSION`, but `generate`, `diff` and `pki-parity` also have their own precondition
      `talosctl version --client --short | grep -q 'Talos {{ .TALOS_VERSION }}'` (`.taskfiles/talos/Taskfile.yaml`, lines
      199, 307 and 322 at `8c849109`), which only an exact match passes. Replace the three with the same
      "at least `TALOS_VERSION`" check, or drop them where `check-client` already runs first. Test it: with a 1.15 client
      and `TALOS_VERSION` still v1.14.8, `task talos:generate`, `task talos:diff -- mc1` and `task talos:pki-parity -- mc1`
      all get past their preconditions, and a client older than `TALOS_VERSION` is still refused.
      Impact: none on merge (task files only).
      Done when: the PR is open with those test results.
- [ ] **1.3 talosctl 1.15 in the workspace.** After 1.2 is merged. `mmalyska/containers` already pins
      `talosctl = "1.15.0"`. The workspace gets it once the owner merges the dev-workstation image update in home-ops
      (this restarts the workspace). A 1.15 client works with v1.14 nodes.
      Done when: `talosctl version --client --short` prints v1.15.x in the workspace and in the owner's laptop devcontainer
      (same image, pinned by digest in `.devcontainer/devcontainer.json`), `talosctl -n 192.168.48.2 version` still works,
      and the owner's `task talos:generate` renders every node with `TALOS_VERSION` still v1.14.8 (it runs only in the
      laptop devcontainer, which holds the `TALHELPER_*` secrets).
- [ ] **1.4 Check that the CRI customization takes effect, and act on it.** Under containerd config v3 (and v4),
      `enable_unprivileged_ports` and `enable_unprivileged_icmp` live in `plugins."io.containerd.cri.v1.runtime"` and
      `discard_unpacked_layers` in `plugins."io.containerd.cri.v1.images"`. `all/40-cri-customization.yaml` used
      `io.containerd.grpc.v1.cri`. Find out what is in effect (containerd source, the Talos base `hack/cri-plugin.part`, the
      containerd startup config line in `talosctl logs cri`).
      Owner's decision (2027-01-01), after the finding that the patch had no effect: **remove the patch** and keep today's
      behavior (unprivileged ports and ICMP on by containerd default, `discard_unpacked_layers = true` from the Talos base);
      not enforcing `discard_unpacked_layers = false`, which nothing needs. Document it in `provision/talos/README.md`.
      A pod test (an unprivileged container binds port 80, `ping` without `NET_RAW`) needs a pod created in the cluster:
      only with the owner's consent, otherwise NOT RUN with that reason.
      Done when: the findings are in plan.md "Progress" and the PR removing the patch is merged (the owner's merge confirms
      the decision; impact: none on merge; applying removes the fragment and restarts containerd once per node, one node at a time).
- [x] **1.5 Baselines for the comparison after the upgrade.** From Prometheus, record per control-plane node for the
      last 7 days: etcd WAL fsync p99 (`histogram_quantile(0.99, sum by (instance, le) (rate(etcd_disk_wal_fsync_duration_seconds_bucket[5m])))`),
      etcd backend commit p99, and node disk I/O time on `nvme0n1`. Also the image pull durations of the last rollout if
      they are available (kubelet `kubelet_image_pull_duration_seconds`).
      Done when: the values are in plan.md "Progress".
- [ ] **1.6 Dry run of the v1.15 contract (no commit).** The owner runs it in the laptop devcontainer (render needs the
      `TALHELPER_*` secrets) and shares only the masked diff (`scripts/mask.sh`). With a talosctl 1.15 client, render each node with
      `TALOS_CONTRACT=v1.15` and compare with the v1.14 render through `scripts/normalize.sh`. List every document and
      field the new base adds or changes. Expected: the etcd documents, `DiskSMARTConfig`, `WorkloadResourceConfig`,
      KubePrism `readinessCheck`, worker `trustdCheckExtKeyUsage`, and PKI key types only if new secrets were generated
      (they must not be: the secrets bundle is reused).
      Done when: the list is in `.plans/talos-1-15-upgrade/evidence.md` and each item is matched with a task in phase 3
      or a decision (D4).
- [ ] **1.7 nv1 image gate (read-only, repeat until it passes).** `custom-installer-jp7:<target>` exists; upstream's
      README names the `<target>` release; the plain tag and the compound tag have the same digest; the compound tag carries a
      7.3 kernel. Check upstream's notes on the nvgpu modules for 7.3 and on any firmware or `cdi-setup` change.
      Same check as task 3.1 in `.plans/nv1-upstream-installer/tasks.md`.
      Done when: all of the above hold and are recorded with the digests. Until then the plan is `blocked` after phase 1.

- [ ] **1.8 Compare the etcd CA in `pki-parity.sh` (PR).** Today the script compares the Kubernetes and aggregator CAs,
      the service account key and the etcd encryption settings, not the etcd CA, so the contract bump (3.2) could render
      a different etcd CA and still pass. Add `etcd_ca_crt` and `etcd_ca_key`: the legacy side from
      `.cluster.etcd.ca.crt` and `.cluster.etcd.ca.key` (base64), the document side from the issuing CA of `EtcdCAConfig`
      (field names as in the v1.15 schema), and if `EtcdCAConfig` has accepted CAs, an `etcd_ca_certs` like `ca_certs`.
      Both are required on a control-plane node (MISSING when absent) and expected absent on a worker. Hash only, no values
      printed, as for the other fields. Cover legacy-to-legacy, legacy-to-document, changed key and missing material in
      `provision/talos/tests/test_pki_parity.sh`. Valid now: both sides are legacy on v1.14 (D6).
      Impact: none on merge (script and tests only).
      Done when: the tests pass, the owner's `task talos:pki-parity` (laptop devcontainer) prints `etcd_ca_crt ok` and `etcd_ca_key ok` for mc1 to mc3, and the PR is open.

## Phase 2: Upgrade

- [ ] **2.1 Pre-flight (read-only, the day before the window).** Ceph `HEALTH_OK`; all CNPG clusters Ready; the
      talos-backup etcd snapshot from the last 24 h exists; no TalosUpgrade or KubernetesUpgrade run is active;
      `kubectl get nodes` all Ready on v1.14.8; the control-plane and worker schematics return 200 on the
      image factory for `<target>`; task 1.7 still holds for `<target>` (the plain tag has not moved; if `<target>` moved to a newer patch since 1.7,
      repeat 1.7 for it); and the workspace talosctl is at least `<target>`, compared directly and always, even when 1.7
      used the same patch (`task talos:check-client` still compares with main's `TALOS_VERSION` until the upgrade PR merges):
      `have=$(talosctl version --client --short | sed -n 's/^Talos v//p'); want=<target without v>;
      [ "$(printf '%s\n' "$want" "$have" | sort -V | head -n1)" = "$want" ]`.
      Done when: each item is PASS in plan.md "Progress".
- [ ] **2.2 Fix up the upgrade PR.** On #6885 (or its replacement): if the release notes are still for v1.16.0-alpha.0,
      comment with the link to the `<target>` release. The PR comment carries the impact statement: on merge Argo CD updates
      TalosUpgrade `cluster`; tuppr upgrades mc1, mc2, mc3 then nv1 in the Sunday 07:00 window, one at a time, each
      drained and rebooted; the dev-workspace node (mc1 on 2027-01-01) reboots and ends SSH sessions; a node that
      fails the health gate stops the run. Rollback: revert the PR before the window; after a node upgraded,
      `talosctl rollback` by the owner.
      Done when: the comment is posted.
- [ ] **2.3 Owner merges the upgrade PR** (GITOPS_TRIGGER, the owner's action with the impact statement above).
      Before the window, check that the TalosUpgrade target is `<target>` and the phase is `MaintenanceWindow`.
- [ ] **2.4 Watch the run (read-only).** Follow `kubectl get talosupgrade cluster -w`, the tuppr Job logs and the
      alerts. If the run parks at `PrePullFailed`, stop and go back to task 1.7. If a node fails, the owner decides on
      `talosctl rollback`.
- [ ] **2.5 Check each node after the run (read-only).** All nodes report Talos `<target>` and kernel 7.3.x; kubelet
      v1.36.8; `talosctl get extensions` shows i915, intel-ucode and nut-client on mc1 to mc3, and upstream's
      `nvidia-tegra-nvgpu` on nv1; the nut-client service is running; `talosctl service cri` is Running on every node
      (it does not wait for the TPM lock); `talosctl get pcrlockstatus` exists; etcd has 3 healthy members;
      Ceph `HEALTH_OK`; the nv1 GPU checks from task 3.2 of `.plans/nv1-upstream-installer/tasks.md`.
      `task talos:diff -- <node>` is empty for every node (tuppr already patched the live installer image).
      Done when: each item is PASS, and the nv1 plan's task 3.2 is ticked there too.

## Phase 3: Post (needs v1.15 on every node)

- [ ] **3.1 Comparison with the baselines.** Repeat task 1.5 for the 7 days after the upgrade.
      Done when: recorded. If etcd WAL fsync p99 got clearly worse, open task 3.8.
- [ ] **3.2 Contract bump to v1.15 (PR).** Set `TALOS_CONTRACT=v1.15` in `provision/talos/scripts/lib.sh` and
      handle each item from task 1.6: keep the four D4 documents and delete anything else the base adds (D4); move `controlplane/10-etcd-metrics.yaml`
      to an `EtcdMemberConfig` patch with the same `listen-metrics-urls` and `Apply: live` (Talos restarts etcd itself,
      node by node) (D5); add `EtcdCAConfig` from the existing secrets bundle if the base does not already carry it.
      `scripts/pki-parity.sh` (with the etcd CA fields from 1.8) passes on mc1, mc2 and mc3 before the first apply, with
      `etcd_ca_crt` and `etcd_ca_key` ok and nothing MISSING or DIFFERS; the render tests pass, and the normalized render differs from the v1.14 one
      only in the reviewed items. Update the contract line in `provision/talos/README.md`.
      Impact: none on merge. The owner applies node by node, one control-plane node at a time, waiting until etcd is
      healthy (etcd restarts on each node).
      Done when: the PR is open with that impact statement; after the owner's applies, `task talos:diff` is empty for every node.

      ```sh consent-gated
      task talos:diff -- mc1
      task talos:apply N=mc1
      ```

- [ ] **3.3 SMART status.** If 3.2 did not bring it: add `all/56-disk-smart.yaml` with `DiskSMARTConfig`
      (`interval: 30m`). After the apply, `talosctl get smart` shows a status for the NVMe on every node.
      Update the `node-disk-health` skill (`.agents/skills/`, then `.agents/bin/sync-skills`) with how to read it.
      Done when: PR merged, applied by the owner, and the check passes.
- [ ] **3.4 Trim in chunks.** Add `chunkSize`, `chunkDelay` and `minLength` to `all/55-filesystem-trim.yaml` so the
      weekly trim does not issue all discards at once next to etcd and the Ceph mons. Start with `chunkSize: 1GiB`,
      `chunkDelay: 100ms`, `minLength: 1MiB` and document the choice in the header.
      Done when: applied by the owner, and the next trim shows no etcd fsync spike (compare with the last trim).
- [ ] **3.5 KubePrism readiness check and trustd EKU.** If 3.2 did not bring them: `readinessCheck: true` in
      `all/61-kubeprism.yaml` (anonymous `/readyz` is already allowed); `trustdCheckExtKeyUsage: true` for workers
      (`worker/`). Both are valid only with every control-plane node on v1.15.
      Before the apply, record the serial and expiry of nv1's Talos API serving certificate (it is short-lived, about a
      day on 2027-01-01): `openssl s_client -connect 192.168.48.5:50000 </dev/null | openssl x509 -noout -serial -enddate`
      (a public certificate, no credentials needed).
      Done when: applied by the owner; `talosctl get kubeprismconfig` shows the readiness check; after the recorded
      expiry has passed, nv1 serves a certificate with a new serial and a later expiry, and `talosctl -n 192.168.48.5 version`
      works. An unchanged serial means the renewal did not happen: the check fails, whatever `version` says.
- [ ] **3.6 Host DNS log level.** Add `logLevel: info` under `hostDNS` in `all/20-resolver.yaml` to stop per-query
      debug logging of `dns-resolve-cache`.
      Done when: applied by the owner; the Loki volume of `{service="dns-resolve-cache"}` drops (before and after in "Progress").
- [ ] **3.7 Docs and skills.** `cluster-reference` skill (Talos and kernel versions), `docs/src/k8s/tuppr.md` (the
      first v1.15 run, anything new about the Linux 7.3 nv1 image), `provision/talos/README.md` (contract line, etcd
      documents), the workspace docs for the `os:reader` redacted reads and `talosctl df`.
      Done when: no doc names v1.14 as the running version or contract.
- [ ] **3.8 Only if 3.1 shows a regression: `sync_fs`.** Decide with the owner whether to add a `CRICustomizationConfig`
      with `sync_fs = false` (trades crash consistency of freshly pulled layers for I/O).
      Done when: decided and recorded; a PR only if the owner chooses to change it.
- [ ] **3.9 Close-out.** Move the D7 out-of-scope items and any base document deleted under D4 to `.plans/TODO.md`, record the lessons, then "Archive after Ship" in
      `.plans/README.md`.
