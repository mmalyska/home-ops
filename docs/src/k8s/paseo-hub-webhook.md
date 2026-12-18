# Paseo Hub GitHub webhook

Cloudflare protects `paseo-hub-hook.PRIVATE_DOMAIN` with the same custom WAF rules as the
[ArgoCD webhook host](argocd-webhook.md). The first rule lets GitHub's webhook delivery addresses skip the remaining custom
rules. The next rule blocks all other sources on both hosts. Terraform fetches GitHub's IPv4 and IPv6 `hooks` ranges from
`api.github.com/meta` on each plan.

## Public route

Apply the firewall change and verify it is active before publishing the route in T06. The planned GitHub App webhook URL is
`https://paseo-hub-hook.PRIVATE_DOMAIN/webhook`. The external gateway will route only `POST /webhook`. Hub verifies GitHub's
webhook signature, and the Hub interface stays on the internal network.

## Rollback

Remove the T06 public route first. Once the route is gone, revert the firewall change and let HCP Terraform apply the revert.
