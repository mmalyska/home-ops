# Tasks: alerts from Discord to ntfy

The plan is in [plan.md](plan.md). Status values: planned, in_progress, review, blocked, complete. T tasks are the agent's, H tasks the owner's.
A pull request names the plan: `Plan: mmalyska/home-ops:.plans/alerts-ntfy/plan.md` and `Task: T01`.

- [ ] H01 User, tokens and topic
- [ ] T01 ntfy takes alerts
- [ ] T02 Alertmanager sends to ntfy
- [ ] H02 Test, and one week of both
- [ ] T03 Discord ends
- [ ] H03 Remove what is left

## H01 — User, tokens and topic

- Status: planned. Owner: **owner**. Dependencies: none.
- Steps:
  1. Generate a token (`ntfy token generate`) and a password hash (`ntfy user hash`) for a new user `alertmanager`. Both commands run in the ntfy
     image, on the laptop.
  2. In Bitwarden, in the project of the **cluster**: add `alertmanager:<hash>:user` to `NTFY_AUTH_USERS`, add
     `alertmanager:<token>:alertmanager` to `NTFY_AUTH_TOKENS` (both lists are separated by commas), and create `ALERTMANAGER_NTFY_TOKEN` with the token
     alone. Give the orchestrator the ID of the new secret, not its value.
  3. On the phone, subscribe to the topic `alerts` once T01 is live.
- Done: ntfy has restarted with the new user (within an hour, when the ExternalSecret refreshes) and is healthy.

## T01 — ntfy takes alerts

- Status: planned. Grade: strong. Dependencies: H01 before the merge, not before the work.
- Files: `cluster/apps/system/ntfy/values.yaml`, `cluster/apps/system/ntfy/templates/**`, `docs/src/k8s/ntfy.md`.
- Change: `NTFY_AUTH_ACCESS` also gives `owner` read and `alertmanager` write access to `alerts`. The template `cluster-alerts.yml` comes from a ConfigMap,
  mounted read-only at `/etc/ntfy/templates`; a change of it restarts ntfy. The network policy admits Alertmanager's pods.
- Checks: `task lint:manifests -- ntfy`. The template, rendered with Go's `text/template` or a local ntfy, for: one alert, several alerts, resolved,
  no `summary`, no `namespace`, and 60 alerts with long texts (the result stays under 4,096 bytes).
- Done: PR open, green. It says that H01 has to be done before the merge.

## T02 — Alertmanager sends to ntfy

- Status: planned. Grade: strong. Dependencies: T01 merged, and the ID from H01.
- Files: `cluster/apps/system/prometheus-stack/templates/alertmanager-ntfy-token-externalsecret.yaml`,
  `cluster/apps/system/prometheus-stack/templates/alertmanagerconfig-ntfy.yaml`, `cluster/apps/system/prometheus-stack/values.yaml` (comments only).
- Change: an ExternalSecret for `ALERTMANAGER_NTFY_TOKEN`, and an `AlertmanagerConfig` `ntfy` with the same route as `discord` and a webhook receiver.
  `discord` stays as it is.
- Checks: `task lint:manifests -- prometheus-stack`. The rendered route equals the one of `discord` except for the receiver.
- Done: PR open, green.

## H02 — Test, and one week of both

- Status: planned. Owner: **owner**. Dependencies: T02 merged.
- Steps: an agent prepares two test alerts, one `critical` and one `warning`, as a command for Alertmanager's API. Sending them needs the owner's consent. Then compare
  both ways for one week.
- Done: the test alerts and every alert of the week arrived in ntfy, resolved ones too, and
  `alertmanager_notifications_failed_total{integration="webhook"}` did not grow.

## T03 — Discord ends

- Status: planned. Grade: standard. Dependencies: H02.
- Files: `cluster/apps/system/prometheus-stack/templates/alertmanagerconfig-discord.yaml` and
  `alertmanager-discord-webhook-externalsecret.yaml` (removed), `cluster/apps/system/prometheus-stack/values.yaml` (comments), `docs/src/k8s/ntfy.md`,
  `.plans/TODO.md` (the item goes).
- Checks: `task lint:manifests -- prometheus-stack`; no other file names the Discord webhook.
- Done: PR open, green. It lists the objects that stay in the cluster.

## H03 — Remove what is left

- Status: planned. Owner: **owner**. Dependencies: T03 merged.
- Steps: delete the `AlertmanagerConfig` `discord` and the ExternalSecret and Secret `alertmanager-discord-webhook` in `monitoring`; then the webhook in Discord
  and `ALERTMANAGER_DISCORD_WEBHOOK` in Bitwarden.
- Done: Alertmanager's configuration has no Discord receiver.
