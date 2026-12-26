---
status: shipped
owner: repository owner
profile: STANDARD
topology: HANDOFF
base_sha: 1e7d2e2bfb2de6075f8fe73da90a2990d480fe7b
branch: docs/alerts-ntfy-plan
worktree: .worktrees/docs/alerts-ntfy-plan
pr: "#6842, #6851, #6852, #6880"
started: 2026-12-21
updated: 2026-12-26
---

# Alerts: from Discord to ntfy

**Merging the PR that adds this plan approves it, with the decisions D1 to D4.** It is carried out by an orchestrator in the agent platform
(`mmalyska/agent-platform`, `docs/plans/merge-policy/stage-3`, T07 and H03). Every merge is the owner's.

## Scope

Anything else goes back to the owner as a change of this plan.

```yaml
repositories:
  mmalyska/home-ops:
    - cluster/apps/system/ntfy/**
    - cluster/apps/system/prometheus-stack/values.yaml
    - cluster/apps/system/prometheus-stack/templates/alertmanager*
    - docs/src/k8s/ntfy.md
    - .archive/.plans/alerts-ntfy/tasks.md
    - .plans/TODO.md
    - .archive/TODO.md
secrets_new: [ALERTMANAGER_NTFY_TOKEN]
secrets_changed: [NTFY_AUTH_USERS, NTFY_AUTH_TOKENS]
deploys: ntfy settings, one more alert receiver; later one receiver less
restarts: ntfy (seconds, each time its settings or users change)
public: nothing new
merges_by_agents: none
rollback: revert the PR; Discord keeps working until T03
```

## Goal

Alerts of severity `critical` and `warning` reach the owner's phone through ntfy, in a topic of their own, and Discord gets none. Owner's wish of
2026-12-16.

**Not part of it:** a button that silences an alert, new or changed alert rules, Hermes' messages in Discord, and
`review-watch` as a source of alerts (agent-platform decides that later).

## What is there today (read-only checks, 2026-12-21)

- One `AlertmanagerConfig` (`prometheus-stack/templates/alertmanagerconfig-discord.yaml`) sends `critical` and `warning` to Discord: grouped by namespace
  and severity, repeated every 12 hours, with a message when an alert is resolved. 38 messages in 7 days, none failed.
- ntfy 2.38.4 runs in the namespace `ntfy`. Its network policy lets in only the gateways and the agent workspaces. The topic `alerts` is
  mentioned in comments, but nobody may use it.
- **No bridge is needed.** `TODO.md` assumed one. ntfy turns the JSON of Alertmanager's webhook into a message itself: `?template=<name>` picks a file
  from `/etc/ntfy/templates` with `title`, `message` and `priority` (ntfy docs, "Custom templates"). The `AlertmanagerConfig` CRD has
  `webhookConfigs` with a token from a Secret (`httpConfig.authorization.credentials`).

## Design

```text
Alertmanager ── POST http://ntfy.ntfy.svc:8080/alerts?template=cluster-alerts ──> ntfy ──> phone, topic "alerts"
                Bearer token of the user "alertmanager", who may only write to "alerts"
```

The message, from the template `cluster-alerts`:

| | |
|---|---|
| Title | One alert: its summary. Several: `<n> <severity> alerts in <namespace>`. As in Discord. Resolved ones start with `Resolved: ` |
| Text | For each alert its summary and description |
| Priority | `critical` 5, `warning` 4, resolved 3 |

## Rules for the result

- **An alert is never lost because of its text.** ntfy refuses a message that is over 4,096 bytes after the template. So the whole
  message stays under 4,096 **bytes** for any text, also one with characters of several bytes. A cut never splits a character, and a cut text says how
  many alerts the group has.
- A missing `summary`, `description` or `namespace` does not break the template: the name of the alert is used instead.
- Alertmanager calls ntfy inside the cluster, not over the public address.
- The token comes from Bitwarden through an ExternalSecret and appears in no value, log or PR.
- Discord stays unchanged until T03.
- The network policy admits only Alertmanager's pods, not the whole namespace `monitoring`.

## Decisions for the owner

Merging accepts the recommended option of each.

- **D1. ntfy's own template instead of a bridge.** One part less to run and update. The price: no button to silence an alert from the phone.
- **D2. A topic of its own, `alerts`.** You can give it another sound than `agents`, and mute one without the other.
- **D3. Both ways for one week, then Discord ends** (T03). In that week every alert arrives twice.
- **D4. No second way after that.** If ntfy itself is down, or the whole cluster, no alert arrives. Discord has the second gap today as well; the first
  one is new. An outside check of the cluster would close both, and would be a plan of its own.

## Order

```text
H01 (user, tokens) ─> T01 (ntfy) ─> H04 (topic on the phone) ─> T02 (Alertmanager) ─> H02 (test, one week) ─> T03 (Discord ends) ─> H03
```

**H01 comes before T01 is merged:** ntfy does not start when an access rule names a user that is not declared (`cmd/serve.go`, `parseAccess`).
The agents' pushes would then fail as well.

## Impact and rollback

- T01 restarts ntfy. The agents' pushes fail for some seconds. T02 and T03 only reload Alertmanager.
- ntfy or its template is wrong: Discord still has every alert until T03. Revert the PR.
- Argo CD does not prune here: what T03 removes from git stays in the cluster and **keeps sending to Discord** until the owner deletes it (H03).
