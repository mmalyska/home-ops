# Tasks: agent platform trial (Paseo pod and ntfy)

Rules for every task: work in a linked worktree; no secret values, Bitwarden IDs in prose, or the private domain in any
file; render before committing; report each check as PASS, FAIL, NOT RUN (reason) or N/A. Merging deploys through
ArgoCD and needs the owner's fresh consent with the impact statement of `plan.md`. Steps inside the trial pod are
done by the owner (logins) or with the owner present.

## Phase 1: manifests (this branch)

- [x] **1.1 Trial workspace.** `cluster/apps/ai/agent-workspaces`: optional `envRefs`/`signingKeyRef`
      (`templates/workspaces.yaml`), `templates/web.yaml` (Service, internal HTTPRoute, NetworkPolicy per `web`
      entry), `mmalyska-agent-trial` in `values.yaml`, `cluster-secrets` plugin in `app-config.yaml`.
      Done when: `helm template` renders the trial objects and the Hermes objects are unchanged (diff of renders).
- [x] **1.2 ntfy app.** `cluster/apps/system/ntfy` (app-template 5.4.0, `binwiederhier/ntfy` v2.38.4 by digest,
      non-root on :8080, deny-all, declared access, optional `ntfy-auth` secret, external and internal route,
      NetworkPolicy from `envoy-gateway` and `agent-workspaces`).
      Done when: it renders with and without `auth.usersRef`/`auth.tokensRef`.
- [x] **1.3 Checks.** `task lint:all`, `task lint:manifests -- agent-workspaces`, `task lint:manifests -- ntfy`,
      `.agents/bin/check-plans`.

## Phase 2: ntfy secrets (owner, then agent)

- [x] **2.1 Owner creates the ntfy users and token.** With `ntfy user hash` (ntfy is not in the image; in
      dev-workspace run it as `mise x github:binwiederhier/ntfy@2.38.4 -- ntfy user hash`) make bcrypt hashes for users `owner` and `agent-trial`, and
      `ntfy token generate` one token. In Bitwarden create `NTFY_AUTH_USERS`
      (`owner:<hash>:user,agent-trial:<hash>:user`) and `NTFY_AUTH_TOKENS` (`agent-trial:<token>:trial`), and
      `AGENT_TRIAL_NTFY_TOKEN` (the token alone, for the pod). Give the agent the three IDs, never the values.
- [x] **2.2 Agent wires the IDs.** `auth.usersRef`, `auth.tokensRef` in `cluster/apps/system/ntfy/values.yaml`;
      `AGENT_TRIAL_NTFY_TOKEN` in `allowedBwsRefs` and as `envRefs.NTFY_TOKEN` of `mmalyska-agent-trial`, with
      `secrets.env: true` in its pod entry. Render; the `ExternalSecret` names only allowlisted IDs.

## Phase 3: identity (owner decides)

- [x] **3.1 GitHub identity for pushes.** Owner chose `agent-rosie` (2026-12-16): its classic token and signing
      key, the same Bitwarden items as hermes-worker, with `git.configure`. Fine-grained tokens were not possible
      (they cannot reach collaborator repositories). The trial reaches every repository rosie can; agents in it work
      on a scratch repository unless the owner says otherwise.

## Phase 4: trial (owner present)

- [x] **4.1 Start.** SSH to the pod through dev-workspace (`docs/src/k8s/agent-workspaces.md`). Check
      `cat /sys/fs/cgroup/memory.max`. Install Paseo for the user (`mise use -g npm:<paseo package>` or npm into
      `~/.local`), sign in to Claude Code and Codex with the owner's subscriptions, set the Paseo password, relay off,
      listen address on all interfaces at port 6767, then `paseo daemon run` in tmux.
- [x] **4.2 Phone.** On home Wi-Fi, connect the Paseo app to `https://paseo-trial.<private domain>`. Start a Claude and
      a Codex agent on a scratch checkout; lock the phone; check that the app reconnects and shows the current state.
- [x] **4.3 Hooks to ntfy.** Claude Code `Notification` (`permission_prompt`, `agent_needs_input`, `agent_completed`)
      and `Stop`, Codex `PermissionRequest` and `Stop` (or `notify`), each posting to `https://ntfy.<private domain>/agents`
      with `Authorization: Bearer $NTFY_TOKEN`, title (CLI, repository), message, priority, and a click link. Subscribe
      the Android app as `owner`; check pushes arrive on mobile data.
- [x] **4.4 Restart.** The owner restarts the pod mid-turn (command below, consent-gated); record what Paseo keeps.
- [x] **4.5 Write up.** Results into `mmalyska/agent-platform` `docs/evaluation.md`; decide whether Paseo stays the
      client, and the next step (image, Hub, identity).
      Results written on 2026-12-16 (agent-platform branch `docs/paseo-trial-results`, `docs/evaluation.md`,
      "Cluster trial"; hook script and start script in `scripts/`). The owner decided that Paseo stays the client.

```sh consent-gated
# 4.4, owner only: restart the trial pod
kubectl -n agent-workspaces rollout restart deployment ws-mmalyska-agent-trial
```
