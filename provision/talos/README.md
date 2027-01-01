# Talos configuration as code

Machine configs for the four nodes are rendered from small, self-describing patch files layered on top of a
`talosctl gen config` base. Nothing in `clusterconfig/` is edited by hand.

## How a node's config is built

```text
Bitwarden (bws, loaded by .envrc) ──▶ TALHELPER_* environment variables
        │
        ├─ secrets.yaml.tpl ──envsubst──▶ secrets bundle (temp file, deleted afterwards)
        │                                        │
        │                  talosctl gen config (contract pinned in lib.sh) ──▶ base config for the node's role
        │                                                                  │
        └─ patches/all/*  ─▶  patches/<role>/*  ─▶  patches/node/<name>/*   (talosctl machineconfig patch, in this order)
                                                                           │
                                                                           ▼
                                      clusterconfig/home-<node>.yaml  (gitignored, contains secrets)
                                                                           │
                                                          task talos:diff -- <node>   (repo vs live, read-only)
                                                                           │
                                                          task talos:apply N=<node>
```

`scripts/render.sh <node>` does the whole thing; `task talos:generate` runs it for every node in `nodes.yaml`.

## Layout

```text
nodes.yaml                 node index: name, ip, type (controlplane or worker)
secrets.yaml.tpl           maps TALHELPER_* variables to the talosctl secrets bundle format
patches/
  all/                     every node
  controlplane/            control-plane nodes
  worker/                  workers
  node/<name>/             one node
scripts/                   render.sh and the tools around it
tests/                     shell tests for the scripts (tests/run.sh)
clusterconfig/             gitignored output of task talos:generate
```

## Conventions for patch files

- **One document per file**, named `NN-what-it-configures.yaml`. Files merge in directory order (`all`, then the
  role directory, then `node/<name>`) and by file name inside a directory; later files win. A file may not modify
  the same document twice, which is why there is one document per file.
- **Strategic merge patches only.** Scalars override, maps merge, lists append (so do not repeat a value the base
  already has, the PodSecurity `kube-system` exemption is the example). JSON patches are not used.
- **Every file starts with a header**, checked by `scripts/check-patches.sh`:

  ```yaml
  # What:   Serve etcd /metrics over plain HTTP on 127.0.0.1:2381
  # Why:    Prometheus scrapes it through kube-system/metrics-proxy
  # Nodes:  control plane
  # Apply:  reboot (etcd reads its arguments only at start)
  ```

  `Nodes:` must match the directory (`all nodes`, `control plane`, `workers` or the node name). `Apply:` says what
  applying costs: `live` takes effect immediately, `install-only` only matters at the next install or upgrade
  (the `UnattendedInstallConfig` document), `reboot` takes effect only after a node reboot (etcd settings, kernel modules,
  containerd config, environment variables, volume encryption, workload isolation). A reason in brackets is welcome.

- **Variables only in `*.yaml.tpl` files**, and only the ones listed in `TPL_VARS` in `scripts/lib.sh`.
  `envsubst` never touches a plain `.yaml` file, and a `.tpl` file that needs an unset variable fails the render.
  The file name therefore tells you which patches carry secrets or environment values.
- **Config contract pin.** `scripts/lib.sh` pins `talosctl gen config` to `TALOS_CONTRACT` (now `v1.14`, bumped 2026-10-21; it
  matches the Talos version the nodes run). The base it generates is fully multi-document, so a patch must delete what the base adds
  and the cluster does not run: the Flannel document (`controlplane/38`), the control-plane label and taint of `KubeNodeConfig`
  (`controlplane/85`), the generated etcd encryption document (`controlplane/94`, then `95` adds the one the cluster runs) and the
  `default` discovery service document (`all/89`). After a future bump, render with the new contract before and after and compare
  with `scripts/normalize.sh`: the two must be identical, otherwise the base added something that needs a patch.

**No CRI customization.** There is no `CRICustomizationConfig`: containerd runs with the Talos base
(`hack/cri-plugin.part` in siderolabs/talos) and containerd's defaults. Pods may bind ports below 1024 and send ICMP
without extra capabilities (`enable_unprivileged_ports` and `enable_unprivileged_icmp` default to true in containerd 2), and
unpacked layers are discarded (`discard_unpacked_layers = true` in the Talos base). The former `all/40-cri-customization.yaml`
set these under `io.containerd.grpc.v1.cri`, a path containerd 2 ignores for them, so it had no effect and was removed
(plan `.plans/talos-1-15-upgrade`, task 1.4). A new fragment must use the plugin names of the containerd config version Talos
renders: `io.containerd.cri.v1.runtime` and `io.containerd.cri.v1.images` (v3 and v4), and from Talos 1.15 (v4) the server
sections under `plugins."io.containerd.server.v1.*"`. An unknown key is ignored with only a log warning.

## Usage

Render all node configs and the talosconfig:

```bash
task talos:generate
```

Apply config to a node (no reboot; most changes are live, see the `Apply:` line of the file you changed):

```bash
task talos:apply N=mc1
```

Network changes (address, route, MTU, VIP) need a try apply first. `task talos:apply` hardcodes `-m auto`, so run the try step with
`talosctl` directly. The config is applied temporarily and rolls back on its own after the timeout, so a wrong address cannot lock you
out of a node without a console:

```bash
export TALOSCONFIG=$PWD/provision/talos/clusterconfig/talosconfig
talosctl apply-config -n <node-ip> -f provision/talos/clusterconfig/home-<node>.yaml -m try --timeout 90s
# within the 90 s: addresses, routes, hostname and the VIP match the old state, `talosctl -n <node-ip> get operatorspecs` shows no DHCP operator
task talos:apply N=<node>    # persist it (the rollback timer would otherwise revert it)
```

Persist it before the timeout runs out, one node at a time, and wait for the gate between nodes.

Apply config with reboot:

```bash
task talos:apply:restart N=mc1
```

Upgrades are normally rolled out by tuppr (`cluster/apps/system/tuppr`, runbook in `docs/src/k8s/tuppr.md`): merging a
Talos or Kubernetes version bump starts a one-node-at-a-time run behind a health gate. **Do not `task talos:apply` while a
`TalosUpgrade` is running**; `task talos:diff` differs from git until the run ends. `task talos:upgrade` and
`task talos:upgrade:all` are the manual fallback (suspend the `TalosUpgrade` first). A node is only considered done when
it runs the expected version:

```bash
task talos:upgrade:all
```

Compare two directories of rendered configs after normalizing, with secret values masked:

```bash
task talos:parity -- <old-dir> <new-dir>
```

Bootstrap a fresh cluster (first-time only):

```bash
talosctl --nodes 192.168.48.2 apply-config --insecure -f provision/talos/clusterconfig/home-mc1.yaml
kubectl get csr -o name | grep "certificates.k8s.io" | xargs kubectl certificate approve
```

Apply CNI and ArgoCD after bootstrap:

```bash
helm dependencies update cluster/apps/core/cilium
helm template -n kube-system cluster/apps/core/cilium | kubectl apply -f -
kustomize build cluster/apps/core/argocd | argocd-secret-replacer sops -f cluster/apps/core/argocd/secret.sec.yaml | kubectl apply -f -
```

## Changing the config

1. Find or create the patch file: the directory says which nodes it affects, the number sets the order.
   Run `scripts/check-patches.sh` after editing.
2. `task talos:generate`, then inspect `clusterconfig/home-<node>.yaml`.
3. `task talos:diff -- <node>` compares the rendered config with what the node runs (read-only, secrets masked) and
   checks the running Talos version. The diff should show only the change you meant to make.
4. `task talos:config-map` regenerates `docs/src/talos/config-map.md` from the patch headers. Commit it with the
   patch change: `task talos:check` and the `Talos config` workflow fail when it is stale.
5. Apply one node at a time with `task talos:apply N=<node>` and wait for the cluster to be healthy in between
   (`task talos:node_health N=<node>` is the node health gate that `talos:upgrade` also uses).
   Changes marked `reboot` need the cordon, drain, reboot, uncordon routine. Applying never restarts etcd and
   `talosctl service etcd restart` is refused, so an etcd setting only takes effect at the node's next reboot.
   A changed node taint (`KubeNodeConfig` `taints`) on a worker that is already in the cluster is not applied by Talos:
   Kubernetes (NodeRestriction) forbids it. Run `kubectl taint` with admin credentials first, see the
   `talos-node-taints` skill (`.agents/skills/talos-node-taints/SKILL.md`).

Examples:

- A sysctl on the control planes: edit `patches/controlplane/70-sysctls.yaml`.
- A new document (for example `KmsgLogConfig`): add `patches/all/NN-kmsg-log.yaml` with the header and the document.
- A per-node setting: add a file under `patches/node/<name>/`.

## Adding a new node

1. Add the node to `nodes.yaml` (name, ip, type: `controlplane` or `worker`).
2. Create `patches/node/<name>/08-hostname.yaml` (`HostnameConfig`), `10-link.yaml` (`LinkConfig`: address, route, MTU) and, on a control plane, `11-vip.yaml` (`Layer2VIPConfig`). Leave out any `DHCPv4Config`: with no document the link runs no DHCP.
3. Add a per-node install image only if the node needs its own installer (see below). The disk selector comes from `patches/all/30-install.yaml`, so a per-node `UnattendedInstallConfig` patch does not repeat it (a node with another disk needs its own selector in that patch); see "Install settings and reinstalling a node".
4. `scripts/check-patches.sh`, then `task talos:generate`.

### Nodes with their own installer image

There is no per-node `talosVersion` key. A node's expected version is **derived from the tag of the install image**
in its rendered config (`scripts/expected-version.sh`): a Factory image tag such as `v1.14.2` is the version, and a
compound custom installer tag such as `v1.14.2-6.18.54-nvgpu39.2.1-jp7` yields its leading Talos version, `v1.14.2`.
`task talos:upgrade N=<name>` (and `task talos:upgrade:all`) compares the node's running version with that and fails
when the node comes back on something else.

nv1 has its own installer image (a custom build tagged like the other nodes' Factory images, so it follows
`TALOS_VERSION`). It lives in `patches/node/nv1/20-install-image.yaml.tpl`:

```yaml
apiVersion: v1alpha1
kind: UnattendedInstallConfig
installer:
  image: ghcr.io/schwankner/custom-installer-jp7:${TALOS_VERSION}
```

The repo uses the plain Talos version as the tag (`custom-installer-jp7:v1.14.2`; the JetPack 7 installer has its own
repository, r36 stays `custom-installer`). It is an alias that upstream
`schwankner/talos-jetson-orin` pushes next to the compound tag of the same image,
`v<talos>-<kernel>-nvgpu<version>-<jetpack>[-N]` (for example `v1.14.7-6.18.65-nvgpu39.2.1-jp7-3`), so the tag follows
`TALOS_VERSION` like the Factory image of the other nodes and tuppr can patch the live image to the same tag. The
compound tag is still how to find out which kernel and nvgpu build the alias points at.

To move such a node to a new Talos version, bump `TALOS_VERSION`, nothing else. **Confirm a matching custom
installer exists first**, that is, the alias tag `v<new talos>` was pushed by upstream and is the release its README
names (check in `docs/src/k8s/tuppr.md`, "nv1 and the alias tag"). Until 2026-12-08 git named our fork's build
(`ghcr.io/mmalyska/custom-installer-jp7`); it stays the rollback target. nv1's GPU kernel modules (`host1x`, `tegra_drm`, `nvgpu`, …) are ABI-bound to the exact
kernel build in that image, and Talos loads them during the boot sequence before starting services, so a mismatched
image can leave the node with networking up but `apid` never starting: reachable at the TCP level, unmanageable, and
fixable only over the console. See `.archive/.plans/superpowers/specs/2026-08-13-jetson-igpu-design.md` and
`.archive/.plans/superpowers/specs/2026-08-13-jetson-installer-build-design.md`.

The disk selector is not repeated in this file. Before Talos 1.14.5 (siderolabs/talos#14584) `talosctl machineconfig patch`
dropped `provisioning.diskSelector.match` when a later patch merged into the document, so it had to be in the last file
applied for the node; it now lives once in `patches/all/30-install.yaml`. The `talosctl` that renders the config must be
1.14.5 or newer (`task talos:check-client`), otherwise `talosctl validate` fails with "provisioning.diskSelector.match is
required".

#### nv1 boots the wrong UKI after an upgrade (Jetson UEFI)

After an upgrade nv1 reboots into the old version
(upstream `BUGS.md`, [Bug 25](https://github.com/schwankner/talos-jetson-orin/blob/main/BUGS.md#bug-25--same-version-talosctl-upgrade-never-boots-the-new-uki-on-jetson-uefi-reports-success-anyway),
[issue 69](https://github.com/schwankner/talos-jetson-orin/issues/69)).
The `LoaderEntryDefault` EFI variable names the old UKI, sd-boot honours it while that file exists, and the node boots
the old version.

**Cause (found 2026-10-21):** it is not the firmware. In the default reboot mode Talos prepares a kexec into the new
kernel, and on nv1 that fails (`kexec_file(Image): Could not find any suitable kernel location!`, then `failed to load
kernel for kexec: ... cannot assign requested address`). A failed `kexecPrepare` fails the reboot sequence, `machined`
then reverts the boot entry to the previous UKI (`revertBootloader`) and reboots through the firmware, which boots the
old image. Reproduced on a same-version upgrade of nv1 with the Talos logs in Loki: default reboot mode booted the old
UKI (`~1`) although `~2` was installed; `--reboot-mode powercycle` logged `kexec skipped as reboot with power cycle was
requested` and booted the new one. EFI variable writes persisted in every test, and the installer log showed a normal
install. **Fix (2026-11-06):** Talos v1.14.5 treats this failure as "kexec not usable" (siderolabs/talos#14695, upstream
report [#14692](https://github.com/siderolabs/talos/issues/14692)): it logs `kexec is skipped as there is no free memory
region for the kernel` and reboots normally into the new entry. Verified on nv1 with a default-mode same-version upgrade
and no sysctl. Until then nv1 had `kernel.kexec_load_disabled: "1"` as a workaround (`patches/node/nv1/42-sysctl-kexec.yaml`,
removed); `policy.rebootMode: powercycle` or `talosctl upgrade --reboot-mode powercycle` also skips kexec. The stale-UKI rename
that used to follow each nv1 upgrade is no longer needed: the tuppr run of 2026-11-29 (v1.14.5 to v1.14.7) logged the
skipped kexec, `LoaderEntryDefault` already named the new UKI and nv1 booted v1.14.7 on the first reboot. `talosctl
upgrade` and `talosctl health` both still succeed. `task talos:upgrade` now
fails with `ERROR: nv1 runs vX, expected vY` when this happens (the expected version is the alias tag,
`TALOS_VERSION`; the same applies when tuppr does the upgrade: it patches the image to the alias tag). **Do not re-run
the upgrade**, it repeats the same thing. The 1.13 -> 1.14 upgrade hit this.

Check what sd-boot sees and what it picked:

```sh
export TALOSCONFIG=$PWD/provision/talos/clusterconfig/talosconfig
G=4a67b082-0a4c-41cf-b6c7-440b29bb8c4f
for v in LoaderEntryDefault LoaderEntrySelected; do
  printf "$v: "; talosctl read /sys/firmware/efi/efivars/$v-$G -n 192.168.48.5 | tail -c +5 | iconv -f UTF-16LE -t UTF-8
  echo
done
```

If nv1 still comes back on the old version (Talos v1.14.5 or newer should not do this):

1. Do not re-run the upgrade. Read the two EFI variables above and look in Loki for `kexec` and `revertBootloader`
   around the reboot, then report it upstream.
2. Last resort, with the console or the USB image at hand: rename the UKI named by `LoaderEntryDefault` to `.bak` from
   a privileged pod pinned to nv1 (mount `/dev/nvme0n1p1`), then reboot once. After the rename there is no fallback
   entry. The full procedure and script were removed on 2026-12-01; find them with
   `git log -p -S 'Rename the stale UKI' -- provision/talos/README.md`.
3. After any nv1 reboot confirm the running version, `LoaderEntrySelected`, `nvidia.com/gpu: 1`, `/dev/dri` and that CDI
   is still on in containerd, because nv1 no longer carries its own `containerd.toml`:
   `talosctl -n 192.168.48.5 logs cri | grep '"config":"' | tail -1 | grep -o 'enableCDI[^,]*,[^]]*]'` must show
   `enableCDI` true and `cdiSpecDirs` `/run/cdi` (`/var/run` is a symlink to `/run`, where `nvidia-cdi-setup` writes the spec).

Notes:

- Editing `loader/loader.conf` (`default <entry>`) does **not** help: the
  `LoaderEntryDefault` EFI variable outranks it. The installer rewrites that file
  on every install anyway.
- Do not upgrade nv1 before the control plane: worker one minor behind is fine,
  the reverse is not.

## Inspecting the config

`task talos:explain -- mc1` lists, for a node, every patch file in merge order with what it does, why, what applying
it costs, what it touches and which earlier file touches the same top-level item. Without arguments it shows all nodes;
`--markdown` prints the tables used for the generated config map.

`task talos:config-map` writes the same information for all nodes to `docs/src/talos/config-map.md`
(published with the docs). The file is generated from the patch headers, contains no secrets, and CI fails when it
is stale; regenerate it after any change to a patch file.

`task talos:diff -- mc1` renders the node from the repo, reads the config the node actually runs, and shows the
difference with secret values masked, plus the running Talos version against the expected one. It needs the same
environment as `task talos:generate` and a reachable cluster, and changes nothing. A node whose stored install-image tag
lags (for example nv1 after an upgrade) shows up here.

## Install settings and reinstalling a node

`patches/all/30-install.yaml` (explicit `wipe: false`), the role files `controlplane/05` and `worker/05` and
`node/nv1/20` build one `UnattendedInstallConfig` document per node: installer image, disk selector
(`disk.dev_path == "/dev/nvme0n1"`) and `wipe: false`. On an installed node the document is inert apart from
naming the installer image that upgrades use. It is meant to act when a node is not installed yet: a node booted
from USB or PXE in maintenance mode that is given this config should install itself to the matched disk, without a
separate `talosctl install`. **Tested 2026-10-07 in a throwaway arm64 VM (Talos v1.14.2, UTM on a Mac):** booted from the
metal ISO into maintenance mode with an empty NVMe disk, `talosctl apply-config --insecure` with a control-plane config
holding this document, and the node installed itself to `/dev/nvme0n1` (the CEL selector matched), rebooted, and
reported `UnattendedInstallStatus` `installed` with the EFI, META, STATE and EPHEMERAL partitions on the disk. Not tested:
the extensions installer image of the real nodes (the test used the default Image Factory image), a selector that matches
no disk, and `wipe: true`. `wipe` defaults to true in this document and is set to false explicitly, so a wipe stays a
deliberate manual step.

Things to know for a real reinstall:

- The installer image must exist: in 1.14 `ghcr.io/siderolabs/installer:v1.14.2` is a 404 (v1.12 and v1.13 exist), the
  installer is the Image Factory one (`factory.talos.dev/metal-installer/<schematic>:<version>`), which is what the repo uses.
- A worker config cannot be used for a standalone test: a worker's `apid` gets its certificate from `trustd` on a
  control-plane node, so with no reachable cluster endpoint it never starts. Use a control-plane config.
- The VM firmware must have Secure Boot off for the stock ISO (UEFI "Access Denied" otherwise).
- After the install reboot the firmware may boot the ISO again; eject it. Before a config is applied the maintenance
  API presents a self-signed certificate, so `talosctl` with a `talosconfig` fails with "signed by unknown authority";
  use `--insecure` (after the subcommand: `talosctl get disks --insecure -n <ip>`).
- A node booted from the ISO shows the volume error `no such attribute(s): system_disk` in its log until it is installed; it is not a failure.

## Workload isolation

`SecurityProfileConfig` with `workloadIsolation: true` runs CRI containerd, the kubelet and every pod in their own PID and
mount namespace, anchored by the `sandboxd` service, instead of sharing the namespaces of `machined` (PID 1). It is rolled
out node by node (spec `.archive/.plans/superpowers/specs/2026-10-07-talos-workload-isolation-design.md`, plan
`.archive/.plans/superpowers/plans/2026-10-07-talos-workload-isolation.md`). Current state: the setting is explicit for every node through
`patches/all/65-security-profile.yaml`, and isolation has been running on all four nodes since 2026-10-07 (mc3 and nv1
first, then mc2 and mc1).

- **A reboot is needed.** `sandboxd` reads the setting only when it starts, so apply, cordon, drain, reboot, uncordon, in
  both directions. Rollback is the same with `workloadIsolation: false`.
- **The v1.14 contract base carries it with `true`** (the v1.13 base did not). The repo still sets it explicitly for every node
  in `patches/all/65-security-profile.yaml`, so a future base cannot flip it (a render test guards it).
- **nv1 was enabled early** (2026-10-07, the owner's decision, before the spec's soak gate): v1.14.2 has the fix for
  siderolabs/talos#14374 (CRI restart-loops on boot with isolation), and the GPU stack was verified after the reboot.
- **Check a node:** `scripts/isolation-check.sh <node> [on|off]` is read-only. It checks the PID namespace of containerd
  and the kubelet (`NSpid` in `/proc/<pid>/status` has two values inside the sandbox), the live config, the Talos
  services, node readiness, Ceph and etcd. A config that says `true` without a reboot fails it.

## Log shipping to Loki

Every node sends two streams over UDP to the Alloy receiver `cluster/apps/system/alloy/talos-logs`
(Cilium LB IP `192.168.48.32`, namespace `monitoring`), which writes them to Loki:

| Stream                                                  | Patch                        | UDP port                               | Loki labels                                        |
| ------------------------------------------------------- | ---------------------------- | -------------------------------------- | -------------------------------------------------- |
| Service logs (machined, kubelet, containerd, etcd, ...) | `node/<name>/50-log-service` | 5180, `extraTags: {node: <name>}`      | `source=talos-service`, `node`, `service`, `level` |
| Kernel log (kmsg)                                       | `node/<name>/51-log-kernel`  | 5181 mc1, 5182 mc2, 5183 mc3, 5184 nv1 | `source=talos-kernel`, `node`, `level`             |

The kernel stream uses one port per node because `KmsgLogConfig` has no extra tags before Talos v1.15 and the receiver
cannot tell the senders apart otherwise. The patches are per node for the same reason (the node name is not a template
variable). Query with `{source=~"talos-.*", node="nv1"}`. The receiver is `loki.source.syslog` with
`syslog_format = "raw"` (experimental): each datagram is one JSON line, taken as is, and the entry time comes from
`talos-time`. Alloy has no `udplog` receiver.

Why UDP and not TCP: a TCP connection stays pinned to the receiver pod that accepted it. When that pod was replaced, nodes
hung in CLOSE_WAIT toward the old pod for minutes (nv1 about 6, mc1 and mc2 still silent after 1.5) and the queued lines
were lost on reconnect, which would happen on every tuppr rollout that moves the pod. With UDP, nv1 lost about 10 seconds
when the pod was deleted and resumed by itself. The price: nothing is buffered or retried while no receiver pod is
listening, and a line larger than one datagram is dropped. A Service port list cannot repeat a port number, which is why
the ports are 518x and not the TCP 517x of the first version.

Applying the patches is live (no reboot). Check the receiver after a change with `{source=~"talos-.*"}` in Loki: all four
nodes should show service lines every few seconds.

## Checks

`task talos:check` runs, without secrets or a cluster, the patch convention check (`scripts/check-patches.sh`), the
config map freshness check and the shell tests (`tests/run.sh`). The same three run in CI
(`.github/workflows/talos-config.yaml`) on pull requests that touch `provision/talos/**`.

`task talos:check` is deliberately not part of `task lint:all`: `lint:all` is the repo-wide style lint (markdown, yaml,
formatting) and needs no Talos tooling, while the Talos checks need `talosctl` at the pinned version, `yq`, `jq` and
`envsubst`, and take about ten seconds. CI covers them on every pull request that touches Talos files, and
`task talos:check` is the local equivalent.

## Secrets

All secrets come from Bitwarden Secrets Manager: `.envrc` runs `bws` and exports them as `TALHELPER_*` environment
variables (the prefix is inherited from talhelper, which is no longer used). `secrets.yaml.tpl` maps them to the
talosctl secrets bundle format, and the few `.yaml.tpl` patches substitute the values they need. Nothing encrypted
is committed; the rendered files in `clusterconfig/` contain secrets and stay gitignored.

`TALHELPER_CLUSTERNAME` and `TALHELPER_CLUSTERSECRET` feed two places: the secrets bundle (`secrets.yaml.tpl`, as
`cluster.id` and `cluster.secret`) and the `DiscoveryIdentityConfig` document (`patches/all/91-discovery-identity.yaml.tpl`).
`patches/all/92-discovery-legacy-delete.yaml` removes the legacy `cluster.id`, `cluster.secret` and `cluster.discovery`
fields that `talosctl gen config` adds, because Talos refuses them next to the documents. `task talos:diff` masks both
document keys, so it cannot show a changed value; compare by hash (see the discovery spec and plan) if you ever change them.

The PKI documents (`KubeAPIServerCAConfig`, `KubeAggregatorCAConfig`, `KubeServiceAccountConfig`) come from the `talosctl gen config`
base, built from the secrets bundle; they are not patch files. `KubeEtcdEncryptionConfig` is the exception:
`patches/controlplane/94-etcd-encryption-delete.yaml` removes the generated document and
`patches/controlplane/95-etcd-encryption.yaml.tpl` writes it out (key name `key2`, `secretbox` then `identity`, the secret from
`TALHELPER_AESCBCENCYPTIONKEY`) because the key name is part of every stored ciphertext and must never follow a generated default.
`task talos:pki-parity -- <node>` compares the PKI values a node runs with the rendered ones by hash (every trusted CA certificate included) and prints no values; run it
after anything that touches the secrets bundle or the contract. It covers the Kubernetes, aggregator and etcd CAs, the service account
key and the etcd encryption settings; the etcd CA is compared between the legacy `cluster.etcd.ca` and the `EtcdCAConfig` document of
the Talos 1.15 contract, so moving to that document cannot pass with a different CA.
