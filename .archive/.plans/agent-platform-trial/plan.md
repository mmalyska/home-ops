---
status: shipped
owner: repository owner
profile: STANDARD
topology: SOLO
base_sha: f2aff7cb2edaa470dbbfc983d303a6a7be7a54db
branch: feat/agent-platform-trial
worktree: .worktrees/feat/agent-platform-trial
pr: "#6746, #6747"
started: 2026-12-16
updated: 2026-12-16
---

# Plan: agent platform trial (Paseo pod and ntfy)

## Goal

Try the session layer of the owner's agent platform (repository `mmalyska/agent-platform`, `docs/idea.md`) in the
cluster instead of in dev-workspace: a Paseo daemon in its own pod that runs Claude Code and Codex with the owner's own
subscription logins, reached from the owner's phone on the home network, and a self-hosted ntfy that both CLIs push
"needs approval", "blocked" and "finished" events to. The trial answers whether Paseo is good enough as the one
client for Claude and Codex, and whether hooks to ntfy give a usable phone view.

Out of scope: Paseo Hub triggers (after the phone and hooks work), moving Alertmanager off Discord
(later, D6), a priority class for agents, the egress allow list (plan `cilium-observability-egress`, phase 3).

## Context

- dev-workspace (3 GiB) was OOM-killed on 2026-12-15 by a local Paseo trial (daemon plus three agents). Agent servers
  do not run there again.
- Evaluation and research: `mmalyska/agent-platform` `docs/evaluation.md` (Paseo hardening: `paseo daemon run`,
  dictation off, relay off, idle agents kept an hour) and `docs/research-q3-q5-q8.md` (ntfy, hooks of both CLIs).
- Owner decisions of 2026-12-16: Paseo reachable from the home network only; ntfy public with authentication; Android
  phone; Claude and Codex used interchangeably (no Claude Code Remote Control); no Discord for agent events.

## Decisions

| ID  | Decision                                                                                                                                                                                                                    | Why                                                                                                                                                                                                                                          |
| --- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| D1  | The trial pod is a fourth workspace in `agent-workspaces` (`mmalyska-agent-trial`, `charts/workspace`), not a new app                                                                                                       | Reuses the guardrails, deny-all ingress, backups and the owner's SSH jump through dev-workspace. `charts/workspace` is not changed, so dev-workspace and the Hermes workspaces render the same                                               |
| D2  | Paseo is installed and started by the owner over SSH (`paseo daemon run` in tmux), not baked into the image                                                                                                                 | A trial; an image change needs a PR in `mmalyska/containers` and a Renovate bump. Revisit if the trial succeeds                                                                                                                              |
| D3  | Paseo is reached at `paseo-trial.<private domain>` on the internal gateway only (TLS at Envoy, AdGuard DNS), through a Service, HTTPRoute and NetworkPolicy rendered from a `web` list in `values.yaml`; relay stays off    | Owner: home network only. TLS keeps the Paseo password off the Wi-Fi in clear text                                                                                                                                                           |
| D4  | The trial pushes as `agent-rosie`, with the same classic token and signing key as hermes-worker (owner, 2026-12-16; option (b) of task 3.1). `envRefs` and `signingKeyRef` became optional for workspaces without them      | A fine-grained token cannot reach a repository where the account is only a collaborator, so a token scoped to one repository was not possible. `agent-rosie` is not a code owner, so the push and approve split (Hermes ruleset) still holds |
| D5  | ntfy in its own app (`cluster/apps/system/ntfy`), public through the Cloudflare tunnel and on the internal gateway, anonymous access denied, users, tokens and access rules declared (env and an ExternalSecret), no backup | Pushes must arrive away from home. Declared auth makes the database rebuildable                                                                                                                                                              |
| D6  | Alerts move from Discord to ntfy later, through an Alertmanager webhook bridge (for example `xenrox/ntfy-alertmanager`)                                                                                                     | Owner wants Discord gone; a separate change with its own plan                                                                                                                                                                                |
| D7  | The trial pod gets 6 GiB memory (request = limit) and 250m CPU request                                                                                                                                                      | The daemon (~390 MB) plus idle agents (~240 MB each, kept for an hour) plus active agents; 3 GiB was not enough                                                                                                                              |

## Impact of merging

- `agent-workspaces`: new objects only (ServiceAccount, two PVCs of 10 Gi and 20 Gi with VolSync backups, the
  Deployment `ws-mmalyska-agent-trial`, Services, HTTPRoute, NetworkPolicy). The Hermes workspaces render
  byte-for-byte the same, so they do not restart. The app gains the `cluster-secrets` plugin for the route hostname.
- New app `ntfy` in namespace `ntfy` with a public hostname; users `owner` and `agent-trial` from Bitwarden, anonymous
  access denied.
- The admission allowlist of `agent-workspaces` gains one Bitwarden ID (`AGENT_TRIAL_NTFY_TOKEN`).
- Memory: 6 GiB more requested on one control-plane node.

## Status

2026-12-16: draft on branch `feat/agent-platform-trial`; manifests render; ntfy secrets created by the owner and wired
(tasks 2.1, 2.2). Identity: `agent-rosie` (task 3.1). Waiting on the owner for the PR.

2026-12-16: PR #6746 merged and deployed (the first sync after adding the `cluster-secrets` plugin applied a stale
render with literal placeholders; the owner terminated it and the next sync was correct). Trial run with the owner
(tasks 4.1 to 4.4): the phone connects over the LAN route, approvals and denials work, the app reconnects after a lock;
both CLIs push through their hooks to ntfy over Wi-Fi and mobile data; after a pod restart both agents continued from
where they stopped once told to. Results are in agent-platform `docs/evaluation.md`. The owner decided that Paseo
stays the client (task 4.5). The trial pod and ntfy stay deployed.

2026-12-16: shipped (#6746, #6747) and archived. Paseo's "Resume agents after restart" was then tested: agents that were
running continued by themselves after a daemon restart and after a pod restart. Follow-ups are in `.plans/TODO.md`
(self-starting trial pod; alerts to ntfy).
