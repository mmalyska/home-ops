# Tasks: alerts from Discord to ntfy

The plan is in [plan.md](plan.md). Status values: planned, in_progress, review, blocked, complete. T tasks are the agent's, H tasks the owner's.
A pull request names the plan: `Plan: mmalyska/home-ops:.archive/.plans/alerts-ntfy/plan.md` and `Task: T01`.

- [x] H01 User and tokens
- [x] T01 ntfy takes alerts
- [x] H04 Subscribe on the phone
- [x] T02 Alertmanager sends to ntfy
- [x] H02 Test, and one week of both
- [x] T03 Discord ends
- [x] H03 Remove what is left

## H01 — User and tokens

- Status: complete (2026-12-21; the owner gave the ID of `ALERTMANAGER_NTFY_TOKEN`). Owner: **owner**. Dependencies: none.
- Steps:
  1. Generate a token (`ntfy token generate`) and a password hash (`ntfy user hash`) for a new user `alertmanager`. Both commands run in the ntfy
     image, on the laptop.
  2. In Bitwarden, in the project of the **cluster**: add `alertmanager:<hash>:user` to `NTFY_AUTH_USERS`, add
     `alertmanager:<token>:alertmanager` to `NTFY_AUTH_TOKENS` (both lists are separated by commas), and create `ALERTMANAGER_NTFY_TOKEN` with the token
     alone. Give the orchestrator the ID of the new secret, not its value.
- Done: ntfy has restarted with the new user (within an hour, when the ExternalSecret refreshes) and is healthy.

## T01 — ntfy takes alerts

- Status: complete (2026-12-21, PR #6851 merged as aa76d2e, 2 review rounds; ntfy Synced, Healthy, running). Open for T02: `maxAlerts`, and groups still over 128 KiB (see PR #6851 and `docs/src/k8s/ntfy.md`). Grade: strong. Dependencies: H01 before the merge, not before the work.
- Files: `cluster/apps/system/ntfy/values.yaml`, `cluster/apps/system/ntfy/templates/**`, `docs/src/k8s/ntfy.md`.
- Change: `NTFY_AUTH_ACCESS` also gives `owner` read and `alertmanager` write access to `alerts`. The template `cluster-alerts.yml` comes from a ConfigMap,
  mounted read-only at `/etc/ntfy/templates`; a change of it restarts ntfy. The network policy admits Alertmanager's pods.
- Checks: `task lint:manifests -- ntfy`. The template, rendered with Go's `text/template` or a local ntfy, for: one alert, several alerts, resolved,
  no `summary`, no `namespace`, 60 alerts with long texts, and the same with characters of three and four bytes (the result is
  valid UTF-8 under 4,096 bytes).
- Done: PR open, green. It says that H01 has to be done before the merge.

## H04 — Subscribe on the phone

- Status: complete (2026-12-21, confirmed by the owner). Owner: **owner**. Dependencies: T01 merged and live.
- Step: in the ntfy app, subscribe to the topic `alerts` with the login of the user `owner`.
- Done: the app shows the topic without an error.

## T02 — Alertmanager sends to ntfy

- Status: complete (2026-12-22, PR #6852 merged as 2153473 by the owner without a second review; the owner accepted the 128 KiB risk and keeps the Bitwarden ID reference; live: ExternalSecret synced, Alertmanager has the receiver `monitoring/ntfy/ntfy`; branch `feat/alerts-ntfy-t02`; the webhook sets `maxAlerts: 20`, the owner did not object). Grade: strong. Dependencies: H04, and the ID from H01.
- Files: `cluster/apps/system/prometheus-stack/templates/alertmanager-ntfy-token-externalsecret.yaml`,
  `cluster/apps/system/prometheus-stack/templates/alertmanagerconfig-ntfy.yaml`, `cluster/apps/system/prometheus-stack/values.yaml` (comments only).
- Change: an ExternalSecret for `ALERTMANAGER_NTFY_TOKEN`, and an `AlertmanagerConfig` `ntfy` with the same route as `discord` and a webhook receiver.
  `discord` stays as it is.
- Checks: `task lint:manifests -- prometheus-stack`. The rendered route equals the one of `discord` except for the receiver.
- Done: PR open, green.

## H02 — Test, and one week of both

- Status: complete (2026-12-26, closed early by the owner: every alert arrived in ntfy, resolved ones too. 2026-12-22: test alerts critical and warning, and their resolution, arrived in Discord and ntfy, confirmed by the owner; 11:50Z webhook notifications 4, failed 0. 2026-12-26 mid-week check: over 4 days discord 19 and webhook 19 notifications, failed 0 on both, Alertmanager and ntfy not restarted, no errors in ntfy's logs. The owner ended the week of both early). Owner: **owner**. Dependencies: T02 merged.
- Steps: an agent prepares two test alerts, one `critical` and one `warning`, as a command for Alertmanager's API. Sending them needs the owner's consent. Then compare
  both ways for one week.
- Done: the test alerts and every alert of the week arrived in ntfy, resolved ones too, and
  `alertmanager_notifications_failed_total{integration="webhook"}` did not grow.

## T03 — Discord ends

- Status: complete (2026-12-26, PR #6880 merged as cfdaac4 by the owner after 3 review rounds; the owner confirmed the early close of H02 on the PR and approved it with the template comment hunk. The wording outside the plan went to #6881, merged as 622b44a. Argo CD reports the AlertmanagerConfig `discord` and the ExternalSecret `alertmanager-discord-webhook` as needing a prune, and Alertmanager still has the receiver `monitoring/discord/discord`: H03). Grade: standard. Dependencies: H02.
- Files: `cluster/apps/system/prometheus-stack/templates/alertmanagerconfig-discord.yaml` and
  `alertmanager-discord-webhook-externalsecret.yaml` (removed), `cluster/apps/system/prometheus-stack/values.yaml` (comments), `docs/src/k8s/ntfy.md`,
  `.plans/TODO.md` and `.archive/TODO.md` (the item moves there verbatim, see "Archive a TODO item" in `.plans/README.md`).
- Checks: `task lint:manifests -- prometheus-stack`; no file under `cluster/` and nothing in the rendered
  stack names `alertmanager-discord-webhook` any more.
- Done: PR open, green. It lists the objects that stay in the cluster.

## H03 — Remove what is left

- Status: complete (2026-12-26: the owner deleted the AlertmanagerConfig `discord` and the ExternalSecret `alertmanager-discord-webhook`; Alertmanager's receivers are `null` and `monitoring/ntfy/ntfy`, prometheus-stack Synced and Healthy. The Discord webhook and `ALERTMANAGER_DISCORD_WEBHOOK` in Bitwarden moved to `.plans/TODO.md`). Owner: **owner**. Dependencies: T03 merged.
- Steps: delete the `AlertmanagerConfig` `discord` and the ExternalSecret and Secret `alertmanager-discord-webhook` in `monitoring`; then the webhook in Discord
  and `ALERTMANAGER_DISCORD_WEBHOOK` in Bitwarden.
- Done: Alertmanager's configuration has no Discord receiver.
