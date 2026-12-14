# Tasks: drop Coder

Rules for every task: work in a linked worktree; no secret values, private domain or Bitwarden identifiers in any file
except the existing `#gitleaks:allow` reference lines; render before committing (`helm template`, `task lint:manifests --
<app>`); report each check as PASS, FAIL, NOT RUN (reason) or N/A. Merging a PR that touches `cluster/apps/**` deploys
through Argo CD and needs the owner's fresh consent with the impact statement in the task. Coder CLI commands that
change state, Argo CD syncs and live deletes are the owner's actions, each with its own consent. Read-only checks
(`kubectl get`, `argocd app diff`) are allowed.

## Phase 1: the shared chart (PR 1, no workload changes)

- [x] **1.1 Write `charts/workspace/`.** Port from `cluster/apps/ai/coder/workspace-template-dev-workspace/` (`main.tf`,
      `bootstrap.sh`) and `.../workspace-template-agent-workspace/main.tf`: the pod spec, the BWS env loader, and one
      startup script in a ConfigMap. The script copies skel, loads the signing key into the ssh-agent (from BWS or a mounted
      Secret), writes the git config, writes the session environment to a memory `emptyDir` (plan D7), starts
      `bootstrap.sh` in the background where enabled, and ends with `exec /usr/sbin/sshd -D -e -f <config>`.
      Values per workspace: name, namespace labels, image, arch, resources, claims, secrets, Kubernetes and Talos access,
      git identity, `authorizedKeys`, `allowTcpForwarding`, Service type, IP, source ranges, replicas. A checksum
      annotation on the pod template covers the ConfigMap: without it a script change restarts nothing.
      Done when: `helm template` renders both workspace types, and the result differs from the live Deployments only in the
      command, the Coder variables, the checksum, the script and environment volumes, the `managed-by` label and the image.
- [x] **1.2 Render test.** A script in `.github/tests/` checks for both types: the selector equals the live one, password
      login is off, forwarding is on only where asked, the environment file is on the memory volume, and the source ranges
      and `allocateLoadBalancerNodePorts: false` are set on a LoadBalancer Service.
- [x] **1.3 Run the startup script for real** in the `dev-workstation` image as uid 1000, with sshd on localhost, a
      throwaway key and dummy secrets. Check: login works, a second start reuses the host key, the variables of D7 arrive
      in `ssh <host> env`, `sftp` works, no secret is on a disk path, and no zombie processes pile up under sshd.
- [x] **1.4 Migration annotation** (plan D5). In `appset-system.yaml` and `appset-ai.yaml`, let an optional
      `app-config.yaml` key set `argocd.argoproj.io/client-side-apply-migration-manager` on the Application, next to the
      existing `syncWave` annotation. Set it to `HashiCorp` for `dev-workspace` and `agent-workspaces`. Every other
      Application must render unchanged.
- [x] **1.5 PR.** Impact: the two Applications get an annotation. No workload changes: nothing they manage today is owned
      by `HashiCorp`, and no app uses the chart. Rollback: revert. After the merge, check that both live Applications
      carry the annotation; phases 2 and 3 must not merge without it.

## Phase 2: dev-workspace (PR 2, restarts the owner's workspace)

- [x] **2.1 Values.** In `cluster/apps/system/dev-workspace/`, add the chart dependency and the workspace: the image from
      `main.tf`, `authorizedKeys`
      (`ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDecctibuxzTFzeaA2hAkquGKkRHLbPuaCFdWSSaZX4K`), and the LoadBalancer on
      192.168.48.51 (check that it is still free) with the settings of plan D1. Keep the ingress deny-all and add the
      CiliumNetworkPolicy. Keep the provisioner Role (D9). Update the comments that name Coder.
- [x] **2.2 Renovate and Hermes, same PR** (plan D8). Split the `dev-workstation` image into its own PRs for
      `dev-workspace` and for `agent-workspaces`. Check that Renovate detects the image in the new `values.yaml`. In
      `.agents/policy/hermes-merge-policy.md`, remove the digest-only exception for the Coder templates and add
      `dev-workspace` to the denylist (`agent-workspaces` is already there). Update the line about it in the Hermes README.
- [x] **2.3 PR.** Before opening: `argocd app diff dev-workspace --revision <branch>` shows a changed Deployment, a new
      Service, ConfigMap and CiliumNetworkPolicy, and nothing else. Impact: `ws-dev-workspace` restarts and every session
      in it ends, the Coder agent no longer connects, and access is `ssh vscode@192.168.48.51`. Rollback: plan.md.
- [x] **2.4 Owner merges** once the live `dev-workspace` Application carries the annotation of 1.4.
- [x] **2.5 Checks.** Every one must pass before 2.6.
      Access: SSH and VS Code Remote-SSH work from the Trusted VLAN. SSH is refused from another VLAN, over the VPN, and
      from a pod (LoadBalancer IP, ClusterIP and pod IP). Test with the pod on the node that announces the IP and on
      another node.
      Session: `kubectl auth can-i list pods`; `talosctl -n 192.168.48.2 version`; `ssh-add -L` shows the signing key and a
      signed test commit verifies; `GITHUB_TOKEN` and `REMOTE_WORKSPACE` are set; `XDG_CACHE_HOME` points at `/cache`.
      Object: the live Deployment has no `CODER_AGENT_TOKEN` and no field manager `HashiCorp`. If it does, use the fallback in
      plan D5 (needs its own consent).
- [x] **2.6 Remove it from Coder without a destroy** (plan D6):

  ```sh consent-gated
  coder delete home-ops --orphan --yes # the name of this workspace in Coder
  ```

## Phase 3: agent workspaces (PR 3, restarts both Hermes workspaces)

Start after `dev-workspace` has run on the chart for a few days.

- [x] **3.1 Values.** In `cluster/apps/ai/agent-workspaces/`, add the chart dependency and `mmalyska-hermes-main` and
      `mmalyska-hermes-worker`. Template the rest under today's names: PVCs (5Gi/30Gi and 5Gi/50Gi, with
      `Prune=false,Delete=false`), ServiceAccounts, ExternalSecrets (`-env`, `-signing`, `-home-restic`, `-src-restic`) and
      ReplicationSources with the same restic repository path. Take the parameters from the live objects, not from the
      template defaults. Secret references must be in the allowlist. Keep the provisioner Role (D9).
- [x] **3.2 PR.** Before opening: `argocd app diff agent-workspaces --revision <branch>` shows the two Deployments
      changed, and only labels and annotations on the PVCs, Services, ExternalSecrets and ReplicationSources. Impact: both
      workspaces restart, their image moves to the current digest, and Hermes has no terminal for a few minutes. Merge
      while no Hermes task runs. Rollback: plan.md.
- [x] **3.3 Owner merges** once the live `agent-workspaces` Application carries the annotation of 1.4.
- [x] **3.4 Checks.** The owner logs in from the PC with `ProxyJump dev-workspace`. Hermes runs a command in each workspace with no host key warning, and a signed commit verifies. The
      PVCs have the same volume names as before. The next run of all four ReplicationSources succeeds and extends the old
      repositories. No `CODER_AGENT_TOKEN` and no field manager
      `HashiCorp` is left on any object; otherwise the fallback in plan D5, for Deployments only (never delete a PVC).
      `Terraform` is still listed on the ExternalSecrets and ReplicationSources; 3.6 removes it.
- [x] **3.5 Remove them from Coder without a destroy**, then check that the PVCs are still there:

  ```sh consent-gated
  coder delete mmalyska/hermes-main --orphan --yes
  coder delete mmalyska/hermes-worker --orphan --yes
  ```

- [x] **3.6 Make `Terraform` give up its fields** (plan D5), on the 8 ExternalSecrets and 4 ReplicationSources. Run by the
      owner after 3.5, so Coder cannot apply again. First check that `argocd-controller` with operation `Apply` is a
      manager of all 12 objects (`kubectl get … --show-managed-fields -o yaml`); if one is missing, stop. Run the block as
      it is (a server-side dry run) and compare: the `spec` of every object must equal the live one. Then change the first line to
      `DRY=none` and run it again.

  ```sh consent-gated
  DRY=server
  release() { # apiVersion kind name
    printf 'apiVersion: %s\nkind: %s\nmetadata:\n  name: %s\n  namespace: agent-workspaces\n' "$1" "$2" "$3" |
      kubectl apply --server-side --field-manager=Terraform --dry-run="$DRY" -o yaml -f -
  }
  for ws in mmalyska-hermes-main mmalyska-hermes-worker; do
    for s in env signing home-restic src-restic; do release external-secrets.io/v1 ExternalSecret "$ws-$s"; done
    for v in home src; do release volsync.backube/v1alpha1 ReplicationSource "$ws-$v"; done
  done
  ```

  Done when: `Terraform` is no longer a manager of any of them, the app is Synced, the ExternalSecrets are Ready, and the
  next backup run succeeds.

## Phase 4: remove Coder (PR 4, then live deletes)

- [x] **4.1 Preconditions (read-only).** `coder list --all` is empty. No object in `dev-workspace` or `agent-workspaces`
      has the label `app.kubernetes.io/managed-by=coder`. The last nightly database backup is `completed`; record its name
      in plan.md "Progress".
- [x] **4.2 Remove from git.** Delete `cluster/apps/ai/coder/`, the migration annotation of 1.4, `.github/tests/coder-template-push.sh`, the Renovate
      manager for `main.tf`, the provisioner Roles and values in both workspace apps, the `coder` entry in the LiteLLM
      NetworkPolicy, and the `ai/coder` line in `argocd-rbac-cm.yaml`. Keep the name `coder-pool` and add a comment: a
      rename recreates the pool that serves the SSH address.
- [x] **4.3 Docs and skills.** `docs/src/k8s/` (`remote-dev-workspace.md`, `dev-workspace.md`, `agent-workspaces.md`,
      `ai-gateway.md`), `docs/src/general/network.md`, the Hermes README, souls and skills, and the comments in the Talos
      access patch, `.envrc` and `Taskfile.yml`. Retire the `coder-workspace-template-deploy` skill, then run
      `.agents/bin/sync-skills`. Leave dated audits alone.
- [x] **4.4 PR.** Impact: the merge deletes nothing by itself (plan D10). The `coder` Application reports a missing path
      until 4.5. The texts Hermes reads change, so its pod restarts once. Rollback: revert.
- [x] **4.5 Live deletes by the owner** (DESTRUCTIVE: the Coder database and its volumes). No workspace is touched.

  ```sh consent-gated
  kubectl delete role,rolebinding dev-workspace-provisioner -n dev-workspace
  kubectl delete role,rolebinding agent-workspaces-provisioner -n agent-workspaces
  kubectl delete application coder -n argocd
  ```

  The cascade also removes Coder's `EnvoyPatchPolicy` from the `envoy-internal` gateway. It set the WebSocket upgrade there
  next to Coder's own protocol, so check afterwards that apps with WebSockets still work on the internal gateway.

  Then list what is left: `kubectl get all,pvc,cluster.postgresql.cnpg.io,litellmvirtualkeys -n coder`. The cascade has
  missed CNPG clusters before. Deleting leftovers, PVCs and the namespace each needs its own consent.

- [ ] **4.6 Outside this repository (owner).** Remove the Keycloak client `coder`, the Bitwarden secrets only Coder used
      (`CODER_TEMPLATE_ADMIN_TOKEN`, the OIDC client secret), the DNS record if it stays, and the last backup files in S3
      when they are no longer wanted. Open at close-out: moved to `.plans/TODO.md`.

## Phase 5: follow-ups

- [x] **5.1 dotfiles** (separate PR in `mmalyska/dotfiles`, right after phase 2): `docs/remote-workspace.md` and the
      workspace AGENTS template, which tells agents that `CODER` is set and to use `coder update`. `REMOTE_WORKSPACE` stays
      the switch.
- [x] **5.2 cilium-observability-egress:** drop the `coder` namespace from its tasks, and check its planned egress
      policies against the new chart's labels.
- [x] **5.3 Close-out.** Archive this plan ("Archive after Ship" in `.plans/README.md`). Extract the SSH access and
      restart rules into `docs/src/k8s/remote-dev-workspace.md`.
