# ntfy (push notifications)

[ntfy](https://docs.ntfy.sh) sends push notifications to the owner's Android phone. The app is
`cluster/apps/system/ntfy` (namespace `ntfy`). It was added for the agent platform trial (plan
`.archive/.plans/agent-platform-trial/plan.md`): Claude Code and Codex hooks post "needs approval" and "finished"
events to it (the `agent-ntfy` script and hook settings are in the agent-platform repository, `scripts/`). Cluster alerts
come to it as well (plan `.plans/alerts-ntfy/plan.md`): Alertmanager posts its webhook JSON to the
topic `alerts`, and ntfy turns it into a message with its own template, no bridge (see [Alerts](#alerts)).

## Access

- `https://ntfy.<private domain>`, public through the Cloudflare tunnel and on the internal gateway, so pushes arrive
  away from home. The NetworkPolicy admits only the Envoy gateways, the `agent-workspaces` namespace and Alertmanager's
  pods (`app.kubernetes.io/name: alertmanager` in `monitoring`, not the rest of that namespace).
- Anonymous access is denied (`NTFY_AUTH_DEFAULT_ACCESS=deny-all`). Users, tokens and access rules are declared, not
  created by hand:
  - `NTFY_AUTH_ACCESS` in `values.yaml`: `owner` reads `agents` and `alerts`; `agent-trial` may only write to `agents`,
    `alertmanager` only to `alerts`. Every user named there must be in `NTFY_AUTH_USERS`, or ntfy does not start
    (`parseAccess`): add a user to Bitwarden first, then the access rule.
  - `NTFY_AUTH_USERS` and `NTFY_AUTH_TOKENS` come from Bitwarden through the ExternalSecret `ntfy-auth`, whose IDs are
    `auth.usersRef` and `auth.tokensRef` in `values.yaml` (Bitwarden items `NTFY_AUTH_USERS` and `NTFY_AUTH_TOKENS`).
    With either empty, no ExternalSecret exists and ntfy has no users. Hashes come from `ntfy user hash`, tokens from `ntfy token generate`.
  - A user removed from `NTFY_AUTH_USERS` is deleted from the auth database at the next start (ntfy docs).
- The phone subscribes as `owner` with instant delivery; there is no Firebase on a self-hosted server, so nothing goes
  through Google beyond the app's own connection. In the Android app: Settings, Users, add `owner` for the server URL;
  subscribe to `agents` on that server with instant delivery; allow the app to skip battery optimization, or pushes
  arrive late. `owner` cannot publish, so the app's own test message returns 403: test from a pod with the agent token.
- Codex raises `PermissionRequest` also in Auto-review, where a reviewer model decides; the hook reads
  `approvals_reviewer` from the session transcript and pushes only when it is `user`.

## Publish

```sh
curl -H "Authorization: Bearer $NTFY_TOKEN" -H "Title: codex: home-ops" -H "Priority: 4" \
  -H "Click: https://github.com/mmalyska/home-ops/pulls" -d "Needs approval: ..." \
  "https://ntfy.<private domain>/agents"
```

Up to three action buttons per message (`Actions: view, ...; http, ...`).

## Alerts

Alertmanager posts `critical` and `warning` alerts to `http://ntfy.ntfy.svc:8080/alerts?template=cluster-alerts` inside
the cluster, with the token of the user `alertmanager` (AlertmanagerConfig `ntfy` in
`cluster/apps/system/prometheus-stack/templates/alertmanagerconfig-ntfy.yaml`: grouped by namespace and severity,
repeated every 12 hours, resolved ones sent too). Argo CD does not prune here, so the old Discord route removed from git
keeps sending until the owner deletes it (plan step H03). After that, ntfy is the only way alerts leave the cluster:
when ntfy or the whole cluster is down, no alert arrives (plan decision D4; an outside check would close that gap and
needs a plan of its own). The template is `cluster-alerts.yml` in the ConfigMap `ntfy-templates`
(`templates/templates-configmap.yaml`), mounted read-only at `/etc/ntfy/templates`; a change of it restarts ntfy
(Reloader).

| Part     | Content                                                                                                                                                                                      |
| -------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Title    | One alert: its summary. Several: `<n> <severity> alerts in <namespace>`, or `<n> <severity> alerts: <alert name>` without a namespace. `Resolved:` in front when the whole group is resolved |
| Text     | Per alert its summary and description, `Resolved:` in front of a resolved one. A missing summary or description is replaced by the alert's name                                              |
| Priority | Resolved 3, `critical` 5, `warning` 4, anything else 3                                                                                                                                       |

ntfy refuses a title or message over 4,096 bytes after the template, and the alert is then lost. So the template cuts
texts by bytes (summary 250, description 900, labels in the title 60 to 100) without splitting a character, and adds
alerts only while the message stays under 3,800 bytes. A message with any cut, an alert left out or a text shortened,
ends with `<shown> of <total> alerts shown.` (`, texts cut` before the full stop when a text was shortened);
`truncatedAlerts` from Alertmanager counts in the total.

ntfy also refuses a webhook body over 128 KiB (`JSON body too large`) before the template runs, and then the whole group
is lost. 60 alerts with short texts are about 40 KB, but alerts with long descriptions can pass that limit. `maxAlerts` on
the Alertmanager webhook limits only the number of alerts, not their size: in one test, 20 alerts with 1,000 four-byte
characters each made a body of about 106 KB, but 20 descriptions of 2,000 four-byte characters are already 160,000 bytes
before the JSON around them. So `maxAlerts` lowers the risk and does not remove it. The webhook sets `maxAlerts: 20`, and
the owner accepted the rest of the risk (2026-12-22): keep descriptions in alert rules short, and watch
`alertmanager_notifications_failed_total{integration="webhook"}`.

To try the template, render it with ntfy's own code: in a checkout of ntfy at the deployed tag, a test in `server/` that
sets `Config.TemplateDir` to a directory with `cluster-alerts.yml` (taken from `helm template`) and calls
`renderTemplateFromFile` and `handleBodyAsTemplatedTextMessage` with an Alertmanager webhook body.

## State

`/var/lib/ntfy` (PVC `ntfy`, 1 Gi) holds the auth database and the message cache. Both are rebuildable (users come from
the environment, messages are short-lived), so there is no backup.
