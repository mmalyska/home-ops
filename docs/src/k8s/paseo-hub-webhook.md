# Paseo Hub GitHub webhook

Cloudflare protects `paseo-hub-hook.PRIVATE_DOMAIN` with the same custom WAF rules as the
[ArgoCD webhook host](argocd-webhook.md). The first rule lets GitHub's webhook delivery addresses skip the remaining custom
rules. The next rule blocks all other sources on both hosts. Terraform fetches GitHub's IPv4 and IPv6 `hooks` ranges from
`api.github.com/meta` on each plan.

## Public route

The GitHub App `mmalyska-paseo-hub` sends its events to `https://paseo-hub-hook.PRIVATE_DOMAIN/webhook`. The route
`paseo-hub-webhook` (`cluster/apps/ai/paseo-hub/templates/webhook-httproute.yaml`) is on the external
gateway and passes only `POST /webhook`. Every other path and method gets 404. Hub verifies GitHub's signature with `GITHUB_WEBHOOK_SECRET`. The Hub interface stays on the internal network.

A delivery that fails is listed in the App's settings on GitHub, "Advanced", "Recent Deliveries". A 403 comes from Cloudflare: see
"Troubleshooting a delivery" in [ArgoCD GitHub webhooks](argocd-webhook.md).

## Rollback

Turn off "Active" for the App's webhook, which stops the events at once. Then remove the route: Argo CD does not prune, so after the
revert the owner deletes the HTTPRoute. Only when it is gone, revert the firewall change and let HCP Terraform apply the revert.
