# ntfy (push notifications)

[ntfy](https://docs.ntfy.sh) sends push notifications to the owner's Android phone. The app is
`cluster/apps/system/ntfy` (namespace `ntfy`). It was added for the agent platform trial (plan
`.plans/agent-platform-trial`): Claude Code and Codex hooks post "needs approval", "blocked" and "finished" events
to it. Alerts move from Discord to it later, through an Alertmanager webhook bridge.

## Access

- `https://ntfy.<private domain>`, public through the Cloudflare tunnel and on the internal gateway, so pushes arrive
  away from home. The NetworkPolicy admits only the Envoy gateways and the `agent-workspaces` namespace.
- Anonymous access is denied (`NTFY_AUTH_DEFAULT_ACCESS=deny-all`). Users, tokens and access rules are declared, not
  created by hand:
  - `NTFY_AUTH_ACCESS` in `values.yaml`: `owner` reads `agents`; `agent-trial` may only write to `agents`.
  - `NTFY_AUTH_USERS` and `NTFY_AUTH_TOKENS` come from Bitwarden through the ExternalSecret `ntfy-auth`, whose IDs are
    `auth.usersRef` and `auth.tokensRef` in `values.yaml` (Bitwarden items `NTFY_AUTH_USERS` and `NTFY_AUTH_TOKENS`).
    With either empty, no ExternalSecret exists and ntfy has no users. Hashes come from `ntfy user hash`, tokens from `ntfy token generate`.
  - A user removed from `NTFY_AUTH_USERS` is deleted from the auth database at the next start (ntfy docs).
- The phone subscribes as `owner` with instant delivery; there is no Firebase on a self-hosted server, so nothing goes
  through Google beyond the app's own connection.

## Publish

```sh
curl -H "Authorization: Bearer $NTFY_TOKEN" -H "Title: codex: home-ops" -H "Priority: 4" \
  -H "Click: https://github.com/mmalyska/home-ops/pulls" -d "Needs approval: ..." \
  "https://ntfy.<private domain>/agents"
```

Up to three action buttons per message (`Actions: view, ...; http, ...`).

## State

`/var/lib/ntfy` (PVC `ntfy`, 1 Gi) holds the auth database and the message cache. Both are rebuildable (users come from
the environment, messages are short-lived), so there is no backup.
