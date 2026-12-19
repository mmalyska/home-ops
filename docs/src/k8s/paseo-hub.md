# Paseo Hub

[Paseo Hub](https://paseo.sh/docs/hub) starts agent runs from GitHub events. It is part of the agent platform trial
(`mmalyska/agent-platform`, `docs/plans/merge-policy`): a PR in the scratch repository makes Hub start a review by
`rudi-the-brain` in the pod `mmalyska-agent-rudi` ([Agent workspaces](agent-workspaces.md)). App: `cluster/apps/ai/paseo-hub`.

## How it is reached

| Who            | Path                                                                                              |
| -------------- | ------------------------------------------------------------------------------------------------- |
| The owner      | `https://paseo-hub.PRIVATE_DOMAIN`, internal gateway, home network only                           |
| A Paseo daemon | Connects out to the same address and keeps a WebSocket open. Hub never connects to a daemon       |
| GitHub         | `POST /webhook` on a public host of its own, see [Paseo Hub GitHub webhook](paseo-hub-webhook.md) |

Whoever can change a trigger in Hub decides what runs as `rudi-the-brain`, whose token can approve pull requests. So the
interface never gets a public name, registration and new organizations are off, and no pod keeps a login to Hub.

The NetworkPolicy lets in only the Envoy gateways, and lets out only DNS and HTTPS to the internet.

## Settings

- **Version** is pinned by digest. Hub applies database migrations at start, and its changelog may ask for newer daemons first:
  read it before an update.
- **Database:** embedded, on the volume `paseo-hub`, backed up with VolSync every 12 hours. It allows one process, so the
  Deployment uses `Recreate`. Hub also keeps its own generated authentication secret there.
- **The GitHub App** `mmalyska-paseo-hub` is set through `GITHUB_APP_*` and `GITHUB_WEBHOOK_SECRET`. Hub ignores the App unless
  all of them are set.
- **Secrets** are in `templates/credentials-externalsecret.yaml`. A changed one restarts Hub (Reloader).
- **The container** runs as user 1000 with a read-only root file system. It writes to `/data` and `/tmp`.

## Login

The owner is `owner@PRIVATE_DOMAIN`. The address is only a name; Hub sends no mail, so it cannot reset a password.

The account was created at the first start from `PASEO_BOOTSTRAP_ORGANIZATION`, `PASEO_BOOTSTRAP_OWNER_EMAIL` and
`PASEO_BOOTSTRAP_OWNER_PASSWORD`, which were removed after the first login. A new, empty database needs them again: all three
together, because Hub refuses to start with only some of them. Hub then asks for a new password at the first login.

## Turn it off

In the order of how much it stops: turn the triggers off in Hub; run `paseo hub permissions revoke hub.execute` in the rudi pod,
after which Hub can start nothing there; or set `replicas: 0`.

Reverting the app's PR does not delete anything, since Argo CD does not prune here. The owner then deletes the application and, if
the data is not needed, the volume.
