---
status: draft
owner: repository owner
profile: STANDARD
topology: SOLO
base_sha: 2e3280388fc2671a90f1ae9c475dd63b8c737b79
branch: docs/drop-coder-plan
worktree: .worktrees/docs/drop-coder-plan
pr: "#6696"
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

- **D1 Access is SSH.** For `dev-workspace`: sshd from the image, as `vscode` on 2222, key login only. A LoadBalancer
  Service on 192.168.48.51 (taken from `coder-pool`, port 22 → 2222) accepts only clients outside the cluster on the Trusted VLAN (owner, 2026-12-14), in two layers:
  - `loadBalancerSourceRanges: [192.168.10.0/24]` on the Service. Cilium checks it on the node that receives the packet,
    before SNAT, so it sees the real client address. `allocateLoadBalancerNodePorts: false`, because the range does not
    cover NodePorts (`bpf-lb-source-range-all-types=false`).
  - A CiliumNetworkPolicy on port 2222 that admits only traffic from outside the cluster and refuses pods, which could
    otherwise use the ClusterIP or pod IP. It cannot filter by subnet: Cilium runs in SNAT mode here, so the pod may see a
    node address.

  UniFi VPN clients have their own subnet and are refused until it is added to the range (open question). The authorized
  key is the owner's `ssh-ed25519 …ZX4K` (full public key in task 2.1). VS Code
  connects with Remote-SSH. Unlike the agent workspaces, `AllowTcpForwarding local` is on, because Remote-SSH and `ssh -L`
  need it. The agent workspaces keep their ClusterIP Services and Service names, so Hermes' `TERMINAL_SSH_HOST` stays
  valid.

- **D2 One shared local chart.** `charts/workspace/` renders one workspace: Deployment, SSH Service, sshd config and the
  startup script. `system/dev-workspace` and `ai/agent-workspaces` use it as a dependency, one alias per workspace or
  through a `range` (task 1.1 decides which, after a test render). The startup logic of both templates moves into the
  chart as a script in a ConfigMap.
- **D3 Keep names, adopt in place.** Every object keeps its live name, labels used by selectors (Deployment selectors are
  immutable) and PVC spec. Argo CD then adopts the live objects instead of creating new ones. Restic repository paths stay
  the same, so the backup history continues.
- **D4 Leave Coder without a Terraform destroy.** Once Argo CD owns a workspace's objects, remove the workspace from Coder
  with `coder delete --orphan`, which skips the destroy. Never a plain `coder delete`: for the agent workspaces it deletes
  the PVCs.
- **D5 Secrets for SSH sessions stay off disk.** sshd gives a login a fresh environment. The BWS variables and the pod
  variables (`TALOSCONFIG`, `SSH_AUTH_SOCK`, `KUBERNETES_SERVICE_*`, `REMOTE_WORKSPACE`, `ARGOCD_OPTS`, `KUBECACHEDIR`)
  are written to an environment file on a memory `emptyDir`, and `~/.ssh/environment` links to it
  (`PermitUserEnvironment`). The agent-workspace template wrote this file to `/cache` (disk); the chart moves it to
  memory for every workspace.
- **D6 A restart happens on merge, so merging is the gate.** With the Deployment in GitOps, a merge that changes the pod
  template restarts the pod. This replaces `coder update`. Workspace image bumps never automerge (Renovate rule), and
  every PR that touches the chart states "restarts workspace X". Auto-sync stays on. The Hermes merge policy must not let
  Hermes merge a bump that restarts its own workspace without the owner (task 3.3).
- **D7 Guardrails.** The provisioner Roles in both namespaces go with Coder. The ValidatingAdmissionPolicies in
  `agent-workspaces` (Talos reader only, ExternalSecret allowlist) stay as defence in depth: they cost nothing and still
  apply to GitOps objects.
- **D8 Removing Coder deletes its data on purpose.** The appsets use `preserveResourcesOnDeletion: false`. Removing the
  `ai/coder` app deletes the CNPG cluster and its PVCs. Before that, take one last on-demand CNPG backup to S3 and keep
  it for the retention period. This is a DESTRUCTIVE action and needs consent.

## Risks

- Adoption fails on an immutable field (Deployment selector, PVC spec). The sync then errors and the live object stays as
  it is. Mitigation: `argocd app diff` before every merge; it must show only the expected changes.
- sshd as the main process: `ssh-agent` and the bootstrap run as background children. If sshd exits, the pod restarts,
  which is acceptable.
- The `cilium-observability-egress` plan (tasks 3.x) lists the `coder` namespace. Update it when this plan ships.

## Rollback

Until phase 4 the Coder app, its database and the templates stay in place. To go back, revert the chart PR, then
`coder create` the workspace again with the same parameters. It references the same PVC names, which survive because of
`Prune=false,Delete=false` (D3).

## Owner answers (2026-12-11)

- Public key given (D1). Port 2222 was first open from anywhere; changed on 2026-12-14 to the Trusted VLAN only (D1).
- Open: the UniFi VPN subnet, if SSH over the VPN is wanted.
- Taken as recommended, open to change before the PR that applies each one: 192.168.48.51 and `coder-pool` keeps its name
  with a comment (task 4.3); auto-sync stays on and a merge is the restart gate (D6); Hermes merges no workspace image
  bump, its own or `dev-workspace`'s (task 3.3); the last Coder database backup follows the 7-day CNPG retention (D8);
  the web terminal, the dashboard and UI start/stop are given up (`replicas: 0` in git, `ssh -L`); the `sandbox` template
  and the `opencode` LiteLLM key go with Coder (task 4.5).

## Progress

- 2026-12-11: plan drafted. Owner answers recorded. Checked: `coder` CLI 2.40.0 has `delete --orphan`.
