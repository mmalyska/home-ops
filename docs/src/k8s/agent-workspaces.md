# Agent workspaces namespace

Namespace `agent-workspaces` holds development workspaces for AI agents (Hermes). The owner's personal workspace is
separate (see [Dev workspace namespace](dev-workspace.md)). The app `cluster/apps/ai/agent-workspaces` owns everything: the
workspaces, the read-only role of their pods, the network policies and the guardrails. The pods come from `charts/workspace`.
They ran on Coder until 2026-12-14 (`.archive/.plans/drop-coder/`).

## What a workspace consists of

| Object                                                                                  | Purpose                                                                                    |
| --------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------ |
| `Deployment` and `ConfigMap` `ws-<name>`                                                | The pod (`dev-workstation` image) and its startup script; a config change restarts the pod |
| PVC `<name>-home`, `<name>-src`                                                         | Home (backed up every 6 h) and `/workspaces` (backed up daily)                             |
| `Service` `<name>-ssh`                                                                  | ClusterIP, port 22 to the pod's sshd on 2222; this is how the agent (hermes) logs in       |
| `ServiceAccount` `<name>`                                                               | Pod identity. Its token is mounted only with `kubernetesAccess`                            |
| `ExternalSecret` `<name>-env`                                                           | The `GITHUB_TOKEN` and other secrets as environment variables, each fetched by its own ID  |
| `ExternalSecret` `<name>-signing`                                                       | The commit signing key, as a file loaded into an in-pod ssh-agent                          |
| `ExternalSecret` `<name>-{home,src}-restic` and `ReplicationSource` `<name>-{home,src}` | VolSync backups, one restic repository per volume                                          |

No BWS machine token goes into the pod. A token reads its whole project, and the free tier has a single shared project, so
the pod gets exactly the secrets named in `values.yaml` and cannot list the others.

## Add a workspace

1. Create its secrets in Bitwarden (in the project the cluster `bitwarden` store reads) and an SSH key pair for the agent
   (`ssh-keygen -t ed25519`).
2. In `values.yaml`, add the secret IDs to `allowedBwsRefs` (the API server refuses any other ID), an entry to `workspaces`
   (sizes, `envRefs`, `signingKeyRef`) and one with the same name to `workspace.workspaces` (`authorizedKeys`, `git`).
   Other settings are in `charts/workspace/values.yaml`. Talos access would also need a `serviceaccounts.talos.dev`
   `<name>-talos` here; no workspace has one.
3. If another pod than Hermes must log in, add it to `sshClients`.

**A new secret for an existing workspace takes two PRs:** first the ID in `allowedBwsRefs`, then, after that is synced, the
entry in `envRefs`. Argo CD's server-side diff tests the changed ExternalSecret against the list that is live. If the ID is
not in it yet, the admission policy refuses the test, the app shows `ComparisonError`, and nothing syncs, the new list
included (it happened with #6784).

## Agent platform trial

`mmalyska-agent-trial` is not a Hermes workspace. It holds the trial of the owner's agent platform (plan
`.archive/.plans/agent-platform-trial/plan.md`): a Paseo daemon in its own container of the pod that runs Claude Code and Codex with
the owner's own logins. It reads the cluster with the same read-only role as the Hermes workspaces (no Secrets, no `exec`). It may also restart and scale workloads in the namespaces listed in its `restartScaleNamespaces` (today `rook-ceph`):
ClusterRole `agent-workspaces-restart-scale`, bound by a RoleBinding in each listed namespace to its ServiceAccount only.
It can evict or delete pods and set `replicas` through the `deployments/scale` and `statefulsets/scale` subresources.
`kubectl rollout restart` is not possible on purpose: it needs `patch` on the workload, which can also change its image,
command or mounted Secrets. Delete the pods instead. Each such action still needs the owner's consent (RUNTIME_MUTATION in
`AGENTS.md`). The rules in `/opt/agent-rules/cluster.md` come from the agent-platform repository and still say read only. It pushes as `agent-rosie`, with the same token and signing key as
`hermes-worker`, and has `NTFY_TOKEN` and `NTFY_URL` for the hooks that push agent events to ntfy ([ntfy](ntfy.md)), and
`PASEO_PASSWORD` for the login to its Paseo daemon. `envRefs` and
`signingKeyRef` are optional: without them no ExternalSecret is rendered (set `secrets.env` or `secrets.signing` of the
pod to `false` as well). Memory is 6 GiB.

A workspace can publish web ports to the home network with a `web` list in `values.yaml`. Each entry renders, in
`templates/web.yaml`, a Service `<name>-<web name>`, an HTTPRoute `https://<host>.<private domain>` on the internal
gateway (TLS at Envoy, name in AdGuard only) and a NetworkPolicy that opens that port to the Envoy pods. The
hostname uses `<secret:private-domain>`, so the app runs with the `cluster-secrets` plugin.

A workspace can run long-running programs beside sshd with a `daemons` list in its pod entry (`charts/workspace`): one
container each, with the workspace's image, user, environment and volumes, its own `command`, `resources` and extra
`env`. Daemon containers do not mount the signing key file; they sign through the ssh-agent socket. An empty list
renders nothing, so adding the option changed no other workspace. The trial publishes Paseo
(port 6767) as `paseo-trial`.

Running Paseo in the trial pod (the owner does every step over SSH, since `dev-workspace` has no `exec` there):

- Paseo, its plugin `/opt/paseo-plugins/platform-resume` (continues agents after a usage limit, from
  `mmalyska/agent-platform`) and the hook script `/usr/local/bin/agent-ntfy` come from the `dev-workstation` image.
  Nothing is installed on the home volume, and Paseo is updated by updating the image.
- The container `paseo` (`daemons` in `values.yaml`, a `charts/workspace` option) runs `paseo daemon run`. The kubelet
  starts it with the pod and restarts it when it exits; each start sends a "paseo (<workspace>): daemon started" push. Do not start a second daemon over SSH (the port is taken);
  `paseo` commands in an SSH session need `export PASEO_HOST=127.0.0.1:6767` to reach this one, because the CLI looks for a
  process in its own container. Never follow its advice to run `paseo daemon start`. Logs: `kubectl -n agent-workspaces logs
deploy/ws-mmalyska-agent-trial -c paseo`. Only `daemon run` reads environment variables; `daemon start` ignores them.
- On a new home volume the container writes `~/.paseo/config.json`: plugins on, `platform-resume` required (the daemon
  does not start without it) and agents resumed after a restart. It never changes an existing config; if the plugin
  entry there differs, the start push says so.
- **The password comes from Bitwarden** as `PASEO_PASSWORD` (`envRefs`), one per pod and used nowhere else, since the
  agents in the pod can read it. Change it in Bitwarden, wait for the ExternalSecret (up to 1 h), then restart the pod;
  `paseo daemon set-password` is refused while the variable is set. Without a password the container waits, because Paseo
  would run without authentication.
- A new home volume needs only the owner's logins of Claude Code and Codex. The `agent-ntfy` hooks of both are in the image
  (`/etc/claude-code/managed-settings.d/agent-ntfy.json`, `/etc/codex/hooks.json`) and need no trust; they do nothing in
  pods without `NTFY_URL` and `NTFY_TOKEN`. Do not repeat them in `~/.codex/hooks.json`, or every push may come twice.
- If the required plugin keeps the daemon from starting: `paseo plugin unrequire platform-resume --offline`.
- `PASEO_HOSTNAMES` must name the route's host, or every request through Envoy gets "403 Host not allowed". The web UI
  is off by default (`/` answers 404 while `/api/health` answers 200); `PASEO_WEB_UI_ENABLED=true` turns it on. Relay
  and dictation stay off (`PASEO_RELAY_ENABLED=false`, `PASEO_DICTATION_ENABLED=false`).
- A web page from another Paseo's address can connect only if its origin is allowed, or the daemon logs "Rejected connection
  from origin" and the client shows "Transport closed (code 1006)". Paseo allows the union of `PASEO_CORS_ORIGINS`
  (comma-separated) and `daemon.cors.allowedOrigins` in `~/.paseo/config.json`. These manifests set only the variable: the trial
  daemon allows dev-workspace's Paseo (`paseo-dev`), so its web UI can add the trial as a second host, and dev-workspace sets
  none, so a page from the trial pod cannot reach the pod with more rights. An origin saved in a config file stays allowed after
  the variable is removed: check both when access is unexpected. The password applies either way.
- With "Resume agents after restart" on (`agents.resumeOnStartup`, saved in `~/.paseo/config.json`), agents that were
  running continue by themselves when the daemon starts again; tested after a daemon and a pod restart.
- Memory: 1.5 GiB for sshd and SSH sessions, 4.5 GiB for the `paseo` container and its agents.
- **The container `renovate-merge`** (agent-platform `scripts/renovate-merge.md`, from the image) merges the Renovate pull requests that
  `rudi-the-brain` approved under the Renovate policy, with `merge-pr`, and watches each merge with `merge-watch`. It uses no model and
  runs a cycle every five minutes. It merges as `agent-rosie` with the pod's `GITHUB_TOKEN` and pushes through `NTFY_URL` and
  `NTFY_TOKEN` (the pod's environment; no new secret). Its state is `~/.local/state/renovate-merge/state.json` on the home volume. It
  merges nothing in a repository whose `renovate` is `off` in agent-platform `agent-rules/repositories.yaml`, or while `merging` is
  `off`. Memory: 256 MiB. Logs: `kubectl -n agent-workspaces logs deploy/ws-mmalyska-agent-trial -c renovate-merge`. To stop it, set
  `renovate: off` there, or remove the container from `values.yaml`.
- Results and open steps: agent-platform `docs/research/evaluation.md`, "Cluster trial".

### The reviewer pod

`mmalyska-agent-rudi` is built like the trial pod and reviews pull requests for the agent platform (agent-platform
`docs/plans/merge-policy`). What differs:

- It acts as `rudi-the-brain`, with the token and signing key of `hermes-main`. It is a separate pod from the trial's for the same
  reason as the two Hermes workspaces: whoever writes a change must not hold the token that approves it.
- Paseo Hub (app `paseo-hub`) starts its agents. The daemon connects out to Hub, and Hub may start agents only after the
  owner has granted `hub.execute` in the pod. `paseo hub permissions revoke hub.execute` there is the off switch.
- Its Paseo is `paseo-rudi` on the home network, with its own password (`AGENT_RUDI_PASEO_PASSWORD`).
- Memory is 4.75 GiB: 512 MiB for sshd, 4 GiB for the daemon (three reviews at once, about 600 MiB each) and 256 MiB for
  `review-watch`. At 2.5 GiB, three reviews started together ran the daemon out of memory every time.
- The start script is the trial's, through a YAML anchor in `values.yaml`, so a change to it restarts both pods. Its
  start push names the workspace.
- **Which repositories:** agent-platform, containers and this one get comments only ("Would approve"), the scratch repository gets real
  approvals. The list is agent-platform `agent-rules/repositories.yaml`. A new repository needs a line there, one in
  `REVIEW_WATCH_REPOS`, and the owner adds it to the installation of the GitHub App `mmalyska-paseo-hub`.
- **The container `review-watch`** (agent-platform `scripts/review-watch.md`, from the image) watches over the reviewer and uses no
  model. Every five minutes it reads `paseo hub status`: if the daemon is not connected to Hub or lacks `hub.execute` twice in a
  row, it pushes once, and again when it is well. It also asks GitHub which open pull requests by `agent-rosie` and the owner in
  `REVIEW_WATCH_REPOS` have no review by `rudi-the-brain` of their latest commit, starts such a review again through the Hub
  trigger `review-missing` (5 and 15 minutes after it first sees the commit, never while a review runs, at most twice), and tells
  the owner after 20 minutes. It also runs `merge-gate` on each approval by `rudi-the-brain` and tells the owner about one that
  the gate does not allow. It calls Hub's home-network address, since the public route serves only GitHub's `/webhook`. The
  trigger's secret is `PASEO_HUB_REVIEW_WEBHOOK_SECRET` (`envRefs`, as `REVIEW_WEBHOOK_SECRET`); every container of the pod can
  read it, and it can start that one trigger only. Its state is `~/.local/state/review-watch/state.json` on the home volume.
  Logs: `kubectl -n agent-workspaces logs deploy/ws-mmalyska-agent-rudi -c review-watch`. To stop it, turn off the trigger in Hub,
  or remove the container from `values.yaml`.

## Change, restart, stop

A merge that changes the pod restarts it and cuts off the agent's running command, so merge when no Hermes task runs.
Renovate opens a separate PR for the image of these workspaces, and Hermes may not merge it. `replicas: 0` stops a workspace.

## How hermes connects

Hermes runs in the `hermes-agent` namespace and uses SSH. It has two workspaces, one for each profile:

| Profile                      | Workspace       | Service host                                                    | GitHub account   |
| ---------------------------- | --------------- | --------------------------------------------------------------- | ---------------- |
| `default` (`rudi-the-brain`) | `hermes-main`   | `mmalyska-hermes-main-ssh.agent-workspaces.svc.cluster.local`   | `rudi-the-brain` |
| `worker` (`agent-rosie`)     | `hermes-worker` | `mmalyska-hermes-worker-ssh.agent-workspaces.svc.cluster.local` | `agent-rosie`    |

Both have read-only Kubernetes access and no Talos access. `hermes-worker` has a larger `/workspaces` volume (50 Gi).

**Why two workspaces and not one.** Each pod holds exactly one GitHub token and one signing key, under one unix user, and
the workspaces cannot reach each other. That keeps the split between pushing (`agent-rosie`, not a code owner) and
approving (`rudi-the-brain`, a code owner) enforced by GitHub: the ruleset needs a code-owner approval of the latest push,
and the worker, which reads most of the untrusted text (diffs, changelogs, CI logs), never holds the token that can give
it. The Hermes command deny lists are a policy, not a sandbox, so one shared workspace (a worktree per profile) would let
the worker use the other token. The cost is that the profiles cannot read each other's files: the worker hands back
evidence in kanban comments and code on a pushed branch (`implement-task` skill, "Hand back"). Owner decision 2026-11-16,
plan decision P17 in `.archive/.plans/hermes-orchestration/plan.md`.

**Why no shared handoff volume.** A volume mounted in both workspaces was the middle option, and it is feasible: the
CephFS StorageClass `ceph-filesystem` serves ReadWriteMany, while the workspace PVCs today are ReadWriteOnce on
`ceph-block`. It keeps the tokens apart, so isolation of credentials is unchanged. It does not reduce the blast radius,
it widens it: anything the worker writes there is untrusted text that `default` reads and may act on, a second
prompt-injection path next to the card comments. Handoff would be easier only for large outputs. It saves only the tokens
of the evidence comments, which the 40-line cap in `implement-task` already keeps small. In return it adds a mount to the
workspace template and a cleanup job to maintain. A volume the worker writes and `default` mounts read-only is
reconsidered only if TODO sub-item 2 (context cost per call, PR #6321) shows that evidence comments are a large share of
the input tokens.

- **Network.** The namespace has an ingress deny-all. `allow-ssh-from-agents` opens port 2222 of the workspace pods to the
  pods listed in `sshClients` (values.yaml): the Hermes pod (`app=hermes-agent`) in `hermes-agent`, and the owner's
  `dev-workspace` pod as a jump host. Nothing else reaches it.
- **Keys.** Each workspace has its own SSH key pair. The private keys are Bitwarden items `HERMES_MAIN_WS_SSH_KEY` and
  `HERMES_WORKER_WS_SSH_KEY`. The Hermes chart copies them at every pod start to `/opt/data/ssh/hermes-main.key` and
  `/opt/data/ssh/hermes-worker.key` (mode 600), and removes the old `sandbox-devops.key`. The public half of each is that
  workspace's `authorizedKeys`. Both items must be in the `cluster` Bitwarden project, and a private key stored there
  must end with a newline.
- **Target.** Each profile selects its SSH terminal with `terminal.backend: ssh` in its `config.yaml` and reads the target
  from its `.env` ([Hermes docs](https://hermes-agent.nousresearch.com/docs/user-guide/features/tools)):
  `TERMINAL_SSH_HOST`, `TERMINAL_SSH_USER=vscode`, `TERMINAL_SSH_PORT=22` and `TERMINAL_SSH_KEY=/opt/data/ssh/hermes-{main,worker}.key`;
  `terminal.cwd` is `/workspaces`. The chart writes these keys (`hermes.profileEnv`). One profile has one SSH target. The server
  host key is kept on the home volume, so `known_hosts` stays valid when a workspace restarts onto a new pod.
- **File tools.** Hermes `write_file` refuses paths outside `/opt/data`, so the `file` toolset is off and files are edited through the terminal.
- **Repository rules.** Startup context files such as `AGENTS.md` are not loaded from the workspace over SSH. The skills read the
  repository's `AGENTS.md` from the default branch explicitly.
- **Shell.** Hermes runs commands non-interactively (no TTY). Tools come from `/usr/local/bin` shims, so no shell init is needed.

- **Environment.** Every variable of the pod, the secrets included, reaches SSH sessions through `~/.ssh/environment`, a link to a
  file on a memory volume that is rebuilt at every start.
- **Image.** sshd comes from the `dev-workstation` image (`openssh-server`). It is the pod's main process.

## Git identity and signing

Each workspace acts as its own GitHub account. Its entries in `values.yaml` set it up:

- `envRefs.GITHUB_TOKEN` is that account's classic token (`repo`, `workflow` and `read:org` scopes). It is both the `GITHUB_TOKEN` for `gh` and the
  HTTPS credential for git. There is no SSH authentication key for git.
- `git.userName` and `git.userEmail` (the account name and its GitHub noreply address) are written to `~/.gitconfig` at every start.
- `signingKeyRef` is an SSH signing key. It is loaded into the in-pod ssh-agent and never written to a volume. All of the
  account's commits are signed and show "Verified" on GitHub, because the public half is registered on the account as a signing key.

The Hermes pod holds none of this: the tokens and signing keys exist only in the workspaces.

## How you get in to fix something

The owner's `dev-workspace` key is authorized in both workspaces. The PC connects through `dev-workspace`, next to the
`Host dev-workspace` entry of [Remote development workspace](remote-dev-workspace.md), "Connect":

```text
Host hermes-main hermes-worker
    HostName mmalyska-%h-ssh.agent-workspaces.svc.cluster.local
    User vscode
    ProxyJump dev-workspace
    IdentityFile ~/.ssh/<private key>
    IdentitiesOnly yes
```

Then `ssh hermes-main`. The key is used from the PC and never enters `dev-workspace`, so a process there can reach the port but
cannot log in. Port forwarding is off in these workspaces, so VS Code Remote-SSH does not work with them. Without
`dev-workspace`, use `kubectl exec` from the local devcontainer. `kubectl -n agent-workspaces logs` shows sshd and the startup
script.

Hermes and you share the `vscode` user and the home volume.

## Guardrails

Two kinds of object in this namespace reach beyond it, so `templates/guardrails.yaml` adds ValidatingAdmissionPolicies. They
also apply to what Argo CD creates:

| Policy                                      | Refuses                                                                                                                                        |
| ------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------- |
| `agent-workspaces-talos-reader-only`        | a Talos ServiceAccount with any role but `os:reader` (the namespace may request `os:admin`)                                                    |
| `agent-workspaces-externalsecret-allowlist` | an ExternalSecret that uses another store than `bitwarden`, uses `dataFrom`, or reads a Bitwarden ID outside `resticRefs` and `allowedBwsRefs` |

Without them a mistake in git, or anyone who can create objects here, could mint an `os:admin` Talos credential or read any secret of the shared Bitwarden
store. Do not remove them while the namespace is listed in `allowedKubernetesNamespaces`
(`provision/talos/patches/controlplane/40-talos-api-access.yaml`).

## Remove a workspace

Remove its entries from `values.yaml`. Argo CD does not prune here, so the owner then deletes the Deployment and the other
objects. The PVCs and the restic backups stay until they are deleted on purpose.
