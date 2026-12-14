# Tasks: drop Coder

Rules for every task: work in a linked worktree; no secret values, private domain or Bitwarden identifiers in any file
except the existing `#gitleaks:allow` reference lines; render before committing (`helm template`, `task lint:manifests --
<app>`); report each check as PASS, FAIL, NOT RUN (reason) or N/A. Merging a PR that touches `cluster/apps/**` deploys
through Argo CD and needs the owner's fresh consent with the impact statement in the task. Coder CLI commands that
change state, Argo CD syncs and CNPG backups are the owner's actions, each with its own consent. Read-only checks
(`kubectl get`, `argocd app diff`) are allowed.

## Phase 1: the shared chart (PR 1, no deploy)

- [ ] **1.1 Write `charts/workspace/`.** Port from `cluster/apps/ai/coder/workspace-template-dev-workspace/main.tf` and
      `.../workspace-template-agent-workspace/main.tf`: the pod spec (security context, resources, volumes, Talos and
      signing mounts), the BWS env loader, the startup script (skel copy, ssh-agent and signing key from BWS or from a
      mounted Secret, git config) and `bootstrap.sh`, run in the background. Then `exec /usr/sbin/sshd -D -e -f <config>`.
      Values: name, labels and selector (default to today's), image, arch, resources, PVC names, `bwsSecret` or
      `envSecret`/`signingSecret`, `kubernetesAccess`, `talosAccess`, `authorizedKeys`, `sshd.allowTcpForwarding`,
      `service.type`/`loadBalancerIP`, extra env. Environment file on a memory `emptyDir` (plan D5).
      Done when: `helm template` renders a dev-workspace and an agent-workspace that match the live Deployments
      (`kubectl get deploy -o yaml`) except the Coder agent command and env, `CODER_AGENT_TOKEN` and the
      `managed-by` label, with the selector unchanged.
- [ ] **1.2 Test locally.** A shell test in `.github/tests/` renders both shapes and checks: the selector, no secret in
      the env file path outside the memory volume, `PermitUserEnvironment yes`, `PasswordAuthentication no`, and
      forwarding on only where asked.
- [ ] **1.3 PR.** Impact: none (a chart that no app uses yet). Rollback: revert.

## Phase 2: dev-workspace (PR 2, restarts the owner's workspace)

- [ ] **2.1 Values.** In `cluster/apps/system/dev-workspace/`, add the chart dependency and one workspace entry: image
      moved from `main.tf`, `authorizedKeys`
      (`ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDecctibuxzTFzeaA2hAkquGKkRHLbPuaCFdWSSaZX4K`), `service.type: LoadBalancer` with
      192.168.48.51 (check live first that it is still free), `allowTcpForwarding: local`. Replace the ingress deny-all
      with deny-all plus the CiliumNetworkPolicy of plan D1, and set `loadBalancerSourceRanges` (192.168.10.0/24, plus
      the VPN subnet if the owner gives it) and `allocateLoadBalancerNodePorts: false` on the Service. Remove the
      `dev-workspace-provisioner` Role and RoleBinding and the `provisioner` values. Update the comments that name Coder.
      Done when: `argocd app diff system/dev-workspace` (after the PR branch is pushed, read-only) shows an update of
      Deployment `ws-dev-workspace` (command, env, label), a new Service and NetworkPolicy, and the removed Role, and
      nothing else.
- [ ] **2.2 Access check, after the merge.** SSH to 192.168.48.51 works from the Trusted VLAN, and over the VPN only if
      its subnet is listed. It is refused from another VLAN and from a pod in the cluster (LB IP, ClusterIP and pod IP).
      Test with the pod on the announcing node and on another node: the identity the policy sees can differ (`world` or
      `remote-node`), so confirm which entities the policy needs.
- [ ] **2.3 PR.** Impact: `ws-dev-workspace` restarts once and every session in it ends. After that, the Coder agent
      no longer connects and access is `ssh vscode@192.168.48.51`. Rollback: revert, then `coder start dev-workspace`
      (Coder still holds the workspace).
- [ ] **2.4 Owner merges, then checks from a Trusted VLAN host.** `ssh` and VS Code Remote-SSH log in. In the session:
      `kubectl auth can-i list pods`, `talosctl -n 192.168.48.2 version`, `ssh-add -L` shows the signing key,
      `[ -n "$GITHUB_TOKEN" ]`, `echo $REMOTE_WORKSPACE`. A signed test commit verifies. Repeat over the VPN if its subnet is listed.
- [ ] **2.5 Orphan the Coder record** (plan D4), after 2.4 passes:

  ```sh consent-gated
  coder delete dev-workspace --orphan --yes
  ```

## Phase 3: agent workspaces (PR 3, restarts both Hermes workspaces)

- [ ] **3.1 Values.** In `cluster/apps/ai/agent-workspaces/`, add the chart and a `workspaces` list with
      `mmalyska-hermes-main` and `mmalyska-hermes-worker`. Per workspace, render with today's names: PVCs `-home`/`-src`
      (live sizes: 5Gi/30Gi and 5Gi/50Gi, `Prune=false,Delete=false`), SA, Service `-ssh` (ClusterIP 22 → 2222),
      ExternalSecrets `-env`, `-signing`, `-home-restic`, `-src-restic`, and ReplicationSources with the same restic
      repository path as `main.tf`. Take the parameters (secret references, authorized key, git identity, access flags)
      from the live objects, not from memory. Remove the provisioner Role and RoleBinding, keep the VAPs (D7).
      Done when: `argocd app diff ai/agent-workspaces` shows the two Deployments updated, the other objects adopted
      with no spec change (tracking labels and annotations only), and the Role removed.
- [ ] **3.2 Hermes config.** `TERMINAL_SSH_HOST` stays valid (same Service names). Check that the sshd host key on the
      home volume is reused, so Hermes' `known_hosts` still matches.
- [ ] **3.3 Merge policy.** In `.agents/policy/hermes-merge-policy.md` and `pr-gate-check.py`, replace the
      "Coder workspace templates" digest-only exception with the new values paths, so Hermes cannot merge any workspace
      image bump, its own or `dev-workspace`'s (D6). Add a Renovate rule: no automerge for workspace images. Move the Renovate
      custom manager from `main.tf` to the values files.
- [ ] **3.4 PR.** Impact: both Hermes workspaces restart once and Hermes loses its terminal for about a minute. No
      PVC is recreated. Rollback: revert, then `coder start` each workspace.
- [ ] **3.5 Owner merges, then checks.** Hermes runs a command in each workspace; the next ReplicationSource run
      succeeds into the old repository (snapshot count grows); `kubectl get pvc` shows the same volume names as before.
- [ ] **3.6 Orphan the Coder records:**

  ```sh consent-gated
  coder delete mmalyska/hermes-main --orphan --yes
  coder delete mmalyska/hermes-worker --orphan --yes
  ```

## Phase 4: remove Coder (PR 4)

- [ ] **4.1 Precondition (read-only).** `coder list --all` is empty; no object in `dev-workspace` or `agent-workspaces`
      still has `app.kubernetes.io/managed-by=coder`.
- [ ] **4.2 Last database backup** (D8). Wait for the backup to finish and record its name in plan.md "Progress".

  ```sh consent-gated
  kubectl cnpg backup coderdb-cnpg -n coder
  ```

- [ ] **4.3 Remove.** Delete `cluster/apps/ai/coder/` and `.github/tests/coder-template-push.sh`. Remove the `coder`
      entry and the comment from the LiteLLM NetworkPolicy, `ai/coder` from `argocd-rbac-cm.yaml`, and the Renovate
      `main.tf` manager if 3.3 has not already. Decide whether to rename `coder-pool` or leave it with a comment (a rename
      deletes and recreates the pool; the IP it serves must not move).
- [ ] **4.4 Docs and skills.** Update `docs/src/k8s/remote-dev-workspace.md`, `dev-workspace.md`, `agent-workspaces.md`,
      `ai-gateway.md`, `docs/src/general/network.md`, the Hermes README and souls ("Coder workspace" → "workspace"), the
      Talos access patch comment, `.envrc` and `Taskfile.yml` comments. Retire the `coder-workspace-template-deploy`
      skill (`.agents/skills/`, then `.agents/bin/sync-skills`). Leave dated audits alone.
- [ ] **4.5 PR.** Impact: Argo CD deletes the `coder` app. That deletes the Coder server, the CNPG cluster and its
      PVCs, the template push Job, the `opencode` LiteLLM virtual key and the Coder HTTPRoute. No workspace is touched.
      Rollback: revert, then restore the database from the 4.2 backup. A DESTRUCTIVE merge: consent names the deletion.
- [ ] **4.6 Outside this repository (owner).** Remove the Keycloak client `coder`, the BWS secret
      `CODER_TEMPLATE_ADMIN_TOKEN`, and any DNS record left behind.

## Phase 5: follow-ups

- [ ] **5.1 dotfiles** (separate PR in `mmalyska/dotfiles`): `docs/remote-workspace.md`, the workspace AGENTS template
      (`home/.chezmoitemplates/workspace-agents.md`: "a Coder workspace", `coder update`, the template paths), comments
      in `.chezmoi.toml.tmpl` and `remote-workspace.yaml`. `REMOTE_WORKSPACE` stays the switch.
- [ ] **5.2 cilium-observability-egress:** drop the `coder` namespace from its tasks 3.x.
- [ ] **5.3 Close-out.** Archive this plan ("Archive after Ship" in `.plans/README.md`). Extract the SSH access and
      restart rules into `docs/src/k8s/remote-dev-workspace.md`.
