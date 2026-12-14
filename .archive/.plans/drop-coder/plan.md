---
status: shipped
owner: repository owner
profile: STANDARD
topology: SOLO
base_sha: 2e3280388fc2671a90f1ae9c475dd63b8c737b79
branch: feat/remove-coder
worktree: .worktrees/feat/remove-coder
pr: "#6696, #6712, #6713, #6715, #6717"
started: 2026-12-11
updated: 2026-12-14
---

# Drop Coder: workspaces as plain GitOps apps

## Goal

Run the three static workspaces (`dev-workspace`, `hermes-main`, `hermes-worker`) as ordinary Helm resources synced by
Argo CD, reached over SSH, and remove the Coder platform (server, CNPG database, template push Job, provisioner RBAC).

## Why

Decided by the owner on 2026-12-11. One user, static workspaces, no on-demand provisioning, and nothing but the owner's
manual `coder create` manages workspaces. With that use, Coder's value comes down to the HTTPS agent tunnel. The owner
has never used a workspace outside the home network, and UniFi already provides VPN access. Coder's cost:

- A server, a 2-instance CNPG cluster with S3 backups, a PostSync push Job and its BWS token, and provisioner RBAC with
  guardrails, all to create one Deployment (`dev-workspace`) or a handful of objects (`agent-workspace`).
- Two sources of truth: the live state sits in Coder's Terraform state, which Argo CD cannot see.
- For `agent-workspaces`, deleting a workspace in Coder deletes its PVCs.

## Current state (checked 2026-12-11)

| Workspace       | Namespace          | Objects the template creates                                                                                           | Objects GitOps owns                                          | Access                                                       |
| --------------- | ------------------ | ---------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------ | ------------------------------------------------------------ |
| `dev-workspace` | `dev-workspace`    | Deployment `ws-dev-workspace`                                                                                          | PVCs, SA, Talos SA, BWS ExternalSecret, VolSync, RBAC        | Coder agent only                                             |
| `hermes-main`   | `agent-workspaces` | Deployment, PVCs `-home`/`-src`, SA, Service `-ssh`, ExternalSecrets `-env`/`-signing`/`-*-restic`, ReplicationSources | namespace, provisioner Role, VAP guardrails, NetworkPolicies | Hermes over SSH (`mmalyska-hermes-main-ssh`, port 22 → 2222) |
| `hermes-worker` | `agent-workspaces` | same as `hermes-main`                                                                                                  | same                                                         | Hermes over SSH (`mmalyska-hermes-worker-ssh`)               |

- The `sandbox` (devops) template has no running workspace. Its LiteLLM virtual key `opencode` (in the `coder`
  namespace) and the `coder` namespace entry in the LiteLLM NetworkPolicy exist only for it.
- `coder-pool` (192.168.48.51-59) has no Service in it.
- The dotfiles detect a remote workspace from `CODER=true` or `REMOTE_WORKSPACE`. The template sets `REMOTE_WORKSPACE=1`,
  so dropping `CODER` changes nothing for them.
- This session's workspace (`ws-dev-workspace`) runs on mc3. Its migration ends running sessions once.

## Decisions

- **D1 Access to `dev-workspace` is SSH from the Trusted VLAN only** (owner, 2026-12-14). sshd from the image runs as
  `vscode` on 2222, key login only, behind a LoadBalancer Service on 192.168.48.51 (from `coder-pool`, port 22 → 2222).
  Two layers limit who can connect:
  - `loadBalancerSourceRanges: [192.168.10.0/24]` on the Service. Cilium checks it on the node that receives the packet,
    before SNAT, so it sees the real client address. `allocateLoadBalancerNodePorts: false`, because the range does not
    cover NodePorts (`bpf-lb-source-range-all-types=false`).
  - A CiliumNetworkPolicy on port 2222 that admits only traffic from outside the cluster and refuses pods, which could
    otherwise use the ClusterIP or pod IP. It cannot filter by subnet: Cilium runs in SNAT mode here, so the pod may see a
    node address.

  VPN clients are refused for now; adding their subnet to the range is a one-line change. The documented UniFi policy
  matrix already allows Trusted to reach the cluster VLAN. VS Code connects with Remote-SSH, which needs
  `AllowTcpForwarding local` (as does `ssh -L`).

- **D2 Hermes access does not change.** The agent workspaces keep their ClusterIP Services, Service names and
  NetworkPolicy, and TCP forwarding stays off. Hermes' `TERMINAL_SSH_HOST` stays valid. The owner is added as a second client, through `dev-workspace` as a jump host.
- **D3 One shared local chart.** `charts/workspace/` takes a `workspaces` list and renders the pod, the SSH Service and
  the startup script of each entry. `dev-workspace` and `agent-workspaces` depend on it. Image references live in the
  apps' `values.yaml`, because Renovate ignores `charts/**`.
- **D4 Keep names, adopt in place.** Every object keeps its live name, Deployment selector (immutable) and PVC spec, so
  Argo CD adopts the live objects. Restic repository paths stay the same, so the backup history continues.
- **D5 Argo CD takes over the fields Terraform set.** The live Deployments belong to the field manager `HashiCorp`
  (operation `Update`). Server-side apply keeps what another manager owns, so without a change of owner the old
  `CODER_AGENT_TOKEN` variable would stay in the pod while Argo CD shows the app as Synced. Argo CD can move the ownership
  itself: the Application annotation `argocd.argoproj.io/client-side-apply-migration-manager: HashiCorp` makes a sync hand
  those fields to `argocd-controller` before it applies (checked in the v3.6.4 docs and source). The variable is then
  removed in the same sync, with one restart and no manual delete. The annotation must be on the Application **before** the
  sync that adopts the objects: if that sync runs first, the app ends up Synced and nothing triggers the migration. So it
  ships in phase 1. Fallback if a leftover remains: the owner deletes the Deployment and self-heal creates it clean.
  What this means per object (checked 2026-12-14; none has owner references, and Argo CD tracks by annotation, so the
  `app.kubernetes.io/instance` labels do not clash):

  | Objects Coder created                                                | Field manager          | Handling                                                                            |
  | -------------------------------------------------------------------- | ---------------------- | ----------------------------------------------------------------------------------- |
  | 3 Deployments; for Hermes also 2 Services, 4 PVCs, 2 ServiceAccounts | `HashiCorp` / `Update` | moved by the annotation                                                             |
  | 8 ExternalSecrets, 4 ReplicationSources (Hermes)                     | `Terraform` / `Apply`  | not moved: the migration handles one manager and only `Update`. Adopted as they are |

  The second group needs no transfer to work: the chart renders the same fields and Argo CD forces its values. But a single
  map key deleted from git later (for example `retain.monthly`) would stay live while `Terraform` co-owns it. Task 3.6 ends
  that: the owner applies an empty configuration as the manager `Terraform`, which makes it give up its fields, and they
  stay because Argo CD owns them too. It is safe only after Argo CD has adopted the objects; before that, `Terraform` is
  the sole owner and the same command would try to remove the fields. Do not recreate the ExternalSecrets instead: they own
  the Secrets the running pods use.

- **D6 Leave Coder without a Terraform destroy.** Once Argo CD owns a workspace's objects, the owner removes it from
  Coder with `coder delete --orphan`, which skips the destroy. Never a plain `coder delete`: for the agent workspaces it
  deletes the PVCs.
- **D7 SSH sessions get the pod's environment, off disk.** sshd gives a login a fresh environment, so the startup script
  writes the variables to a file on a memory `emptyDir` and `~/.ssh/environment` links to it (`PermitUserEnvironment`).
  It writes every pod variable except the ones a login sets itself (`HOME`, `PATH`, `PWD`, `OLDPWD`, `SHLVL`, `HOSTNAME`)
  and multi-line values, not a fixed list. A list would miss the image's own variables (`XDG_CACHE_HOME`, `GOMODCACHE`,
  `npm_config_cache`, `TF_PLUGIN_CACHE_DIR`, `MISE_SHARED_INSTALL_DIRS`), and the caches would fill the home volume again.
  `PATH` is not needed: the tools resolve from `/usr/local/bin` (checked 2026-12-14).
- **D8 Merging is the restart gate.** A merge that changes the pod template restarts that pod, which replaces
  `coder update`. Auto-sync stays on. Every such PR states "restarts workspace X". Two things must hold:
  - Renovate opens separate PRs for `dev-workspace` and for `agent-workspaces`. Today one PR bumps the image in both
    templates, the devcontainer and CI, so a single merge would restart all three workspaces.
  - Hermes merges no workspace image bump. Its policy allows digest-only bumps of the Coder templates, because such a
    merge restarts nothing today. That exception goes. Renovate itself automerges nothing in this repository.
- **D9 Coder keeps its rights until phase 4.** The provisioner Roles in both namespaces stay until every workspace has
  left Coder, so phases 2 and 3 can be rolled back. The ValidatingAdmissionPolicies in `agent-workspaces` stay for good.
- **D10 Removing Coder is a merge plus live deletes.** The apps have `prune: false` and the ApplicationSets use
  `create-update`, so merging a deletion removes nothing from the cluster. The owner deletes the leftover Roles, the
  `coder` Application, and then whatever the cascade leaves behind. Deleting the CNPG cluster and its PVCs is DESTRUCTIVE. Auto-prune stays off for both workspace apps (owner, 2026-12-14): it acts on whole objects,
  so it would not solve the co-owned keys of D5, and a dropped or renamed workspace entry in git would delete that
  workspace's Deployment, secrets and backup jobs.
- **D11 The last nightly database backup is enough.** Backups run daily at 02:00, so no manual one is needed. The 7-day
  retention is enforced from inside the cluster and stops with it: the last files stay in S3 until the owner deletes them.

## Risks

- **Lockout.** If sshd does not start after phase 2, `dev-workspace` has no other way in. Mitigation: task 1.3 runs the
  startup script for real before any deploy, and the revert can be merged from the GitHub web UI.
- **Adoption fails** on an immutable field. The sync errors and the live object stays as it is. Mitigation: `argocd app
diff` before each merge. The diff does not show leftover fields of another manager (D5).
- **The network policy sees a node identity** instead of `world` when the packet arrives on another node. Mitigation: the
  policy admits both, and task 2.5 tests both paths.
- **Hermes image jump.** The live Hermes workspaces run an older image digest than the template in git, so phase 3 also
  updates their image.

## Rollback

- **Phase 2 or 3, before the Coder record is orphaned:** revert the PR, then `coder restart <workspace>` (names from `coder list`), which applies
  the template over the Deployment. The new Service and policy stay (no prune) and are deleted by hand.
- **After `--orphan`:** fix forward. `coder create` would fail on the existing Deployment and, for the agent workspaces,
  on the existing PVCs. So orphan only after every check has passed.
- **Phase 4:** before the live deletes, revert the PR. After them, reinstall Coder from git and restore the database from S3.

The PVCs of `dev-workspace` are protected today (`Prune=false,Delete=false`). Those of the agent workspaces are not until
phase 3 adds the same annotation.

## Owner answers

- 2026-12-11: public key given (task 2.1).
- 2026-12-14: SSH from the Trusted VLAN only, no VPN for now (D1).
- 2026-12-14, confirmed: auto-sync with merge as the
  restart gate, and Hermes merges no workspace image bump (D8); the web terminal, the dashboard and UI start/stop are
  given up (`replicas: 0` in git, `ssh -L`); the `sandbox` template and the `opencode` LiteLLM key go with Coder.

## Progress

- 2026-12-11: plan drafted. Owner answers recorded. Checked: `coder` CLI 2.40.0 has `delete --orphan`.
- 2026-12-14: groomed against the repository and the live cluster. Corrected: session environment (D7), field ownership
  at adoption (D5), separate Renovate PRs (D8), app removal without prune (D10), backup retention (D11), rollback.
- 2026-12-14: plan approved by the owner. Approval covers the plan; each merge and live step still needs its own consent.
- 2026-12-14: phase 1 built (chart, test, migration annotation). `.github/tests/workspace-chart.sh` covers 1.2 and 1.3: it
  runs the rendered startup script with the real sshd, for both workspace types. Besides the differences listed in 1.1, the
  chart sets `enableServiceLinks: false`, so Service variables stay out of SSH sessions, and leaves out a TCP probe.
  For phase 3: both the image and the template in git differ from the live Hermes Deployments, and `hermes-main` runs with
  its ServiceAccount token mounted (`kubernetesAccess: true`).
- 2026-12-14: phase 1 merged (#6712); both Applications carry the annotation. Phase 2 prepared. The Renovate split is written
  but not simulated: check that the next `dev-workstation` bump opens a PR of its own for `dev-workspace`.
- 2026-12-14: phase 2 merged (#6713). `dev-workspace` restarted once, `CODER_AGENT_TOKEN` and the manager `HashiCorp` are gone,
  the PVCs kept their volumes, and SSH, VS Code, credentials and commit signing work. Client traffic enters on another node
  than the pod's and reaches it as `remote-node`, so the policy needs both entities. Two pods in `honcho`, on the pod's node
  and on another, time out on the LoadBalancer IP, the ClusterIP and the pod IP. NOT RUN (owner's choice): refusal from
  another VLAN and over the VPN. The Coder record, named `home-ops`, is removed.
- 2026-12-14: phase 3 prepared. The CPU request drops from the live 500m to 100m, which the Coder template already had but the
  running workspaces never got. The owner's key is authorized in both Hermes
  workspaces (owner, 2026-12-14); the PC reaches them with `ProxyJump dev-workspace`, so no key is stored in a pod.
- 2026-12-14: phase 3 merged (#6715). Both Hermes workspaces restarted once and Argo CD owns all 22 objects; the PVCs kept
  their volumes, and no `CODER_AGENT_TOKEN` or manager `HashiCorp` is left. Hermes logs in to both with its own keys and made
  commits (reported by the owner). The owner logs in to both through `dev-workspace` with the owner's key. Nothing inside
  `dev-workspace` can log in by itself. Open in 3.4: the first backups on the new setup.
- 2026-12-14: tasks 3.4 to 3.6 done. The owner started all four Hermes backups by hand; each succeeded on top of the previous
  snapshot of its repository, and the schedules are active again. Both records are removed from Coder, which now has no
  workspace; pods and PVCs were not touched. `Terraform` gave up its fields on all 12 objects, with every `spec` unchanged.
- 2026-12-14: phase 4 prepared. Nothing in the workspace namespaces is labelled `managed-by=coder`. Last database backup:
  `coderdb-backup-20261214020000`, completed.
- 2026-12-14: phase 4 merged (#6717) and the live deletes done by the owner: the provisioner Roles, the `coder` Application
  and the namespace. The cascade removed everything this time, the CNPG cluster and its volumes included; the namespace held
  no Secret or virtual key when it was deleted. No workspace restarted. A WebSocket upgrade to Home Assistant through the
  internal gateway still returns 101 without Coder's `EnvoyPatchPolicy`.
- 2026-12-14: dotfiles updated (`mmalyska/dotfiles` #38). Closed. Open and moved to `.plans/TODO.md`: the cleanup outside the
  cluster (4.6) and the check of the Renovate split (D8).
