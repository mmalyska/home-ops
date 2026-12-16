---
status: shipped
owner: repository owner
profile: QUICK
topology: SOLO
base_sha: 0593c9d259c8f533de2025fca90d629eb90778a1
branch: feat/agent-trial-paseo-daemon
worktree: .worktrees/feat/agent-trial-paseo-daemon
pr: "#6749"
started: 2026-12-16
updated: 2026-12-16
---

# Plan: the agent trial pod starts Paseo by itself

## Goal

After a pod restart the Paseo daemon of `mmalyska-agent-trial` runs again without the owner, and agents that were
running resume (Paseo's "Resume agents after restart", tested in the trial; `.archive/.plans/agent-platform-trial`).
First item of the TODO "Agent platform trial pod: make it run without hands".

## Decisions

- **D1 A second container, not a start hook in `startup.sh`.** `charts/workspace` gains `daemons`: long-running
  programs beside sshd, one container each, with the workspace's image, user, environment and volumes. The kubelet
  starts them with the pod and restarts them when they exit, so no supervisor is needed. Changing `startup.sh`
  would change the config checksum of every workspace and restart dev-workspace and Hermes; `daemons: []` renders
  nothing, so they render byte for byte the same.
- **D2 Paseo stays on the home volume.** The container waits until `~/.local/bin/paseo` exists and runs
  `paseo daemon run`. Putting Paseo and the hook script into the image is the next step of the TODO item.
- **D3 Memory split.** The pod keeps 6 GiB: 1.5 GiB for sshd and the owner's SSH sessions, 4.5 GiB for the daemon and
  its agents (about 1.9 GiB was measured with four idle agents).
- **D4 Least privilege.** Daemon containers do not mount the signing key file; their agents sign through the
  ssh-agent socket on the shared memory volume, as SSH sessions do.
- **D5 A push at every daemon start** ("paseo: daemon started"), so a restart that interrupted agents is not silent.

## Impact of merging

- `agent-workspaces`: the Deployment `ws-mmalyska-agent-trial` changes, so the trial pod restarts once (running
  agents are interrupted and resume). Hermes pods and every other object render the same.
- `dev-workspace`: renders byte for byte the same; no restart.
- Rollback: revert; the pod restarts once more and Paseo is started by hand again.

## Status

2026-12-16: branch ready; renders checked (dev-workspace and Hermes identical, `task lint:manifests` PASS for both
apps). After the merge the owner checks: `kubectl -n agent-workspaces logs deploy/ws-mmalyska-agent-trial -c paseo`,
the "daemon started" push, and that the app connects.

2026-12-16: shipped (#6749) and archived. After the sync the pod runs both containers without restarts; the daemon
listens on 0.0.0.0:6767, dictation is off with no model download, the route answers, an agent was resumed from
persistence, and the Hermes pods did not restart. `paseo-start` in agent-platform now sees a daemon in another
container (agent-platform #10).
