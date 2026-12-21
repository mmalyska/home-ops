# Remote development workspace

An always-on development environment on the cluster, reached over SSH or in the browser and on the phone through [Paseo](#paseo). It is for working on `home-ops` and the owner's other
repositories from the Trusted VLAN. It does not replace the local devcontainer, which stays the place for Talos
admin work and the break-glass environment (see [Local devcontainer](#local-devcontainer-talos-admin-and-break-glass)).
It ran on Coder until 2026-12-14 (`.archive/.plans/drop-coder/`).

| Part                                 | Where                                                                                |
| ------------------------------------ | ------------------------------------------------------------------------------------ |
| Image `dev-workstation`              | Built in `mmalyska/containers`, pinned by digest in the app's `values.yaml`          |
| Pod, startup script, sshd settings   | `charts/workspace`                                                                   |
| Workspace entry, PVCs, backups, RBAC | `cluster/apps/system/dev-workspace`, see [Dev workspace namespace](dev-workspace.md) |

## Connect

SSH with the owner's key, from the Trusted VLAN only. Other VLANs, VPN clients and pods in the cluster are refused. Put this
in `~/.ssh/config`:

```text
Host dev-workspace
    HostName 192.168.48.51
    User vscode
    IdentityFile ~/.ssh/<private key>
    IdentitiesOnly yes
```

With the key in an SSH agent (Bitwarden, for example), save the public key as a file and point `IdentityFile` at that `.pub`
file. `IdentitiesOnly` then makes SSH offer only this key; without it the agent offers every key it holds.

Then `ssh dev-workspace`, or **Remote-SSH: Connect to Host…** in VS Code. Forward a port with `ssh -L`. The host key is on the
home volume, so it stays the same after a restart. Agent forwarding is off: a forwarded agent would hide the signing key.

To allow another network or key, change `sourceRanges` or `authorizedKeys` in `values.yaml`. A changed key restarts the pod.

## What you get

- User `vscode` (UID 1000), no sudo. Tools come from the image (read-only `/opt/mise`). Add more with `mise use -g <tool>` or a
  repository `mise.toml` and `mise install`; they go to the home volume.
- Repositories under `/workspaces/<repo>`, the same paths as the local devcontainer. The dotfiles clone the repository list on
  the first start.
- Docker is not available. Images are built in GitHub Actions.
- Commits are SSH-signed with a dedicated workspace key.
- Resources: 3 Gi memory and 2 CPU for SSH sessions, 4.5 Gi and 2 CPU for Paseo and its agents (limits; to be tuned after two weeks of Paseo).

| Path           | Storage                       | Backup    | After a restart            |
| -------------- | ----------------------------- | --------- | -------------------------- |
| `/home/vscode` | PVC `<workspace>-home`, 15 Gi | Every 6 h | Kept (logins, mise tools)  |
| `/workspaces`  | PVC `<workspace>-src`, 30 Gi  | Daily     | Kept                       |
| `/cache`       | `emptyDir`, 20 Gi limit       | None      | Empty (rebuildable caches) |
| `/tmp`         | `emptyDir`, 5 Gi limit        | None      | Empty                      |

Commit and push work you care about: the source volume is backed up once a day. Claude and Codex logins live on the home volume
and are in its backup (accepted); every other credential is delivered by environment or memory and never written to a volume.
The `bws` CLI's login state is kept on `/cache` (`~/.config/bws/state` is a symlink to it), so it is not backed up.
The VS Code server's own token (`~/.vscode-server/cli/agent-host-token`) does sit on the home volume and is backed up.

## Paseo

The container `paseo` runs the [Paseo](https://paseo.sh) daemon beside sshd, for the owner's chats with Claude Code and Codex (agent-platform
`docs/plans/interactive-paseo`). It uses the same user, volumes, logins, plugins and memory as SSH sessions, and the same rights in the cluster.

- **Address:** `paseo-dev` on the home network or through the VPN, not public. The login is `PASEO_PASSWORD`, used nowhere else. **Whoever has it can do
  what an agent here can:** use a shell, push as `agent-rosie`, sync Argo CD. Unlike SSH, it is not limited to the Trusted VLAN.
- **Tokens:** `ARGOCD_*` and `TERRAFORM_TOKEN` are loaded by the startup script of the SSH container. Paseo takes them from the file that SSH
  sessions use, and does not start before sshd answers. If one is missing, the start push names it; restart the pod.
- **Projects:** one per repository, and one on `/workspaces` for work across repositories. Paseo's own worktrees are in `/workspaces/.paseo-worktrees`. That is set only
  in a new `~/.paseo/config.json`; an existing one is never changed.
- **Pushes** come from chats in Paseo only: `NTFY_URL` is set for this container, not for SSH sessions.
- **After a restart** running chats go on by themselves. It is not connected to Paseo Hub, so nothing else starts here.
- **Never start a second daemon.** `paseo` commands over SSH need `export PASEO_HOST=127.0.0.1:6767`. Logs: `kubectl -n dev-workspace logs deploy/ws-dev-workspace -c paseo`.
- More about Paseo in a pod (password, plugin, resume): [Agent workspaces](agent-workspaces.md).

## First use of a repository

The workspace does not run a repository's `.devcontainer` scripts. Per repository, once after the clone:

```sh
cd /workspaces/<repo>
direnv allow             # loads .envrc, which reads the workspace's BWS project
task precommit:init      # installs the secret-scan and attribution hooks; do not skip
```

Then log in to `claude` and `codex` once (home volume). A checkout does not update itself: `git pull --ff-only`, and
`direnv allow` again after `.envrc` changes.

## Secrets

Names only; values live in the dev BWS project and nothing here names the project.

| Name                                 | Delivered by                                                                     |
| ------------------------------------ | -------------------------------------------------------------------------------- |
| `BWS_ACCESS_TOKEN`, `BWS_PROJECT_ID` | Kubernetes Secret `dev-workspace-bws` (ExternalSecret), as environment variables |
| `GITHUB_TOKEN`                       | `agent-rosie`'s token: Kubernetes Secret `dev-workspace-env` (ExternalSecret)    |
| `PASEO_PASSWORD`, `NTFY_TOKEN`       | The login of Paseo, and its pushes: the same Secret                              |
| `TERRAFORM_TOKEN`                    | Exported from the BWS project at pod start; `.envrc` loads it too                |
| `ARGOCD_AUTH_TOKEN`, `ARGOCD_SERVER` | Same; see the Argo CD account in [Dev workspace namespace](dev-workspace.md)     |
| `SSH_SIGNING_KEY`                    | `agent-rosie`'s key: Secret `dev-workspace-signing`, loaded into an `ssh-agent`  |

The workspace acts as `agent-rosie` on GitHub. It shares the token and the signing key with `hermes-worker` and the agent trial
([Agent workspaces](agent-workspaces.md)), so rotating or revoking one affects all three; restart them afterwards. **The dev BWS
project must not hold a `GITHUB_TOKEN`:** the startup script and `.envrc` would export it over this one.

If commits fail with `Couldn't get agent socket?` or `Couldn't find key in agent?`, check the agent with
`ssh-add -l`: exit code 2 means nothing answers on `/run/signing/agent.sock`, 1 means the agent runs without the key.
`/run/signing` is a memory `emptyDir`, so it survives a container restart (an OOM kill on 2026-11-25, for example) while the
agent does not. The startup script replaces a socket that does not answer and reloads the key. To
recover without a restart, run in a terminal (it reads the key, so it is the owner's action):

```sh
( export SSH_AUTH_SOCK=/run/signing/agent.sock
  ssh-add -l >/dev/null 2>&1; [ $? -eq 2 ] && { rm -f "$SSH_AUTH_SOCK"; ssh-agent -a "$SSH_AUTH_SOCK" >/dev/null; }
  ssh-add - < /run/signing-src/SSH_SIGNING_KEY; ssh-add -l )
```

## Cluster access

- **Kubernetes**: read-only through the pod ServiceAccount. No Secrets, no proxy. `exec` only in the namespaces of
  `execNamespaces` (`llm`, `honcho`, `media`, `nextcloud`; how to add one: [Dev workspace namespace](dev-workspace.md),
  "Boundaries"), and each exec needs the owner's consent. Debugging elsewhere (the Ceph toolbox, `kube-system`) stays on
  the local devcontainer. `kubectl` uses the in-cluster configuration and no kubeconfig exists.
- **Talos**: `os:reader` only, for good. The config has no nodes list, so pass `--nodes`. Mutating Talos work (`apply-config`,
  `upgrade`) stays on the local devcontainer.
- **Argo CD**: read everything; hard refresh; sync and stop a sync (`terminate-op`) on every application except the
  exclusions in `dev-workspace.md` (Argo CD, bootstrap, access control, storage operators, the workspaces). Prune, replace
  and force are the owner's action.
- The consent rules of `AGENTS.md` and `.claude/settings.json` apply here as they do locally. A token that can sync does not
  replace consent for each action.

## Local devcontainer: Talos admin and break-glass

The repository's `.devcontainer`, run on the owner's laptop, is the only environment for changing Talos nodes and the
break-glass environment. One devcontainer serves both: there is no separate admin configuration and no admin pod in the
cluster (decided 2026-12-09; history in `.archive/TODO.md`, "Moved 2026-12-09").

**Runs only there:** `task talos:generate`, `talos:apply` (and `apply:restart`, `apply:reinstall`), `talos:upgrade`,
`talos:upgrade:k8s`, `talos:shutdown`, `talos:pki-parity`, and any recovery while the cluster is unhealthy (Ceph, CoreDNS,
Argo CD down, when the workspace may be down too). Routine Talos upgrades are run by tuppr in the
cluster ([tuppr](tuppr.md)); the devcontainer is for the rest.

**Why not a pod in the cluster.** An admin pod was planned in its own namespace and dropped:

- A pod dies when its node reboots, and every node reboots during an upgrade or an `apply:restart`. Pinning it to one node
  does not help: that node is upgraded too, and the session ends in the middle of the run.
- It cannot help when the cluster itself is down, so the laptop environment is needed anyway.
- `task talos:generate` needs the Talos root-of-trust secrets (`TALHELPER_*`; replacing them means rotating the cluster
  PKI). On the laptop they never enter the cluster. In a pod they would sit next to whatever can create pods in that
  namespace.

**What it needs:**

- Docker on the laptop and a route to the node network (LAN, or the WireGuard VPN run by the host OS).
- `.devcontainer/devcontainer.env` (from `devcontainer.env.sample`, gitignored) with `BWS_ACCESS_TOKEN` for the project
  that holds the `TALHELPER_*` secrets, plus `GITHUB_TOKEN` and `TERRAFORM_TOKEN`. The file is read only when the container
  is created: rebuild after a change.
- On start, when `TALHELPER_OSCERT` is set, `task talos:init` writes `provision/talos/clusterconfig/talosconfig` and an
  admin kubeconfig. `task talos:check-client` fails when `talosctl` is older than `TALOS_VERSION`.

**Keep it working.** A break-glass environment that is opened only in an emergency has usually rotted by then. Open it
before each planned Talos change, run `task talos:diff` and `task talos:version`, and rebuild it after the image digest in
`devcontainer.json` changes.

## Operating it

- **A merge is the restart.** Argo CD syncs automatically, and any change to the pod (image, key, settings, startup script)
  restarts it and ends every SSH session; chats in Paseo go on afterwards. Renovate opens a separate PR for this workspace's image; merge it when nothing runs.
- **Stop and start:** `replicas: 0` or `1` in the workspace entry.
- **Rotated secrets** are read once at pod start, so they need a restart too.
- **No login possible:** read the pod log (`kubectl logs -n dev-workspace deploy/ws-dev-workspace -c workspace`); sshd and the startup script
  write there. Revert the last change on GitHub, which needs no access to the workspace.
- Every variable of the pod reaches an SSH session through `~/.ssh/environment`, a link to a file on the memory volume.
- Removing the workspace entry does not delete the volumes.
- The startup script is tested with `bash .github/tests/workspace-chart.sh`.
