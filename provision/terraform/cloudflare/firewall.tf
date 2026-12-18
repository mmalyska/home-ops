# data "http" "uptimerobot_ips" {
#   url = "https://uptimerobot.com/inc/files/ips/IPv4.txt"
# }

# locals {
#   uptime_ips = split("\n", data.http.uptimerobot_ips.response_body)
# }

# resource "cloudflare_list" "uptimerobot" {
#   account_id  = cloudflare_account.main.id
#   name        = "uptimerobot"
#   kind        = "ip"
#   description = "List of UptimeRobot IP Addresses"
# }

# resource "cloudflare_list_item" "uptimerobot" {
#   account_id = cloudflare_account.main.id
#   list_id = cloudflare_list.uptimerobot.id
#   for_each = toset(local.uptime_ips)
#   ip = each.value
# }

# GitHub webhook delivery ranges (IPv4 and IPv6), refreshed on every plan.
data "http" "github_meta" {
  url = "https://api.github.com/meta"
  request_headers = {
    Accept = "application/json"
  }
}

locals {
  github_hook_cidrs = jsondecode(data.http.github_meta.response_body).hooks
  github_hook_hosts = "http.host in {\"argocd-hook.${local.cloudflare_domain}\" \"paseo-hub-hook.${local.cloudflare_domain}\"}"
}

resource "cloudflare_ruleset" "zone_level_custom_waf" {
  zone_id     = cloudflare_zone.domain.id
  name        = "Custom WAF ruleset"
  description = "Zone-level WAF Custom Rules config"
  kind        = "zone"
  phase       = "http_request_firewall_custom"
  # depends_on  = [
  #   cloudflare_list.uptimerobot,
  # ]

  # Accept UptimeRobot Addresses
  rules = [
    # GitHub's hook ranges skip the rules below on both webhook hosts.
    # All other traffic to those hosts is blocked.
    {
      action = "skip"
      action_parameters = {
        ruleset = "current"
      }
      expression  = "(${local.github_hook_hosts} and ip.src in {${join(" ", local.github_hook_cidrs)}})"
      description = "Allow GitHub webhook deliveries to ArgoCD and Paseo Hub hook hosts"
      enabled     = true
      logging = {
        enabled = true
      }
    },
    {
      action      = "block"
      expression  = "(${local.github_hook_hosts})"
      description = "Block all other traffic to ArgoCD and Paseo Hub hook hosts"
      enabled     = true
    },
    # {
    #   action      = "skip"
    #   action_parameters = {
    #     ruleset = "current"
    #   }
    #   expression  = "(ip.src in $uptimerobot)"
    #   description = "Expression to allow UptimeRobot IP addresses"
    #   enabled     = true
    #   logging = {
    #     enabled   = true
    #   }
    # },
    # Block Countries
    {
      action      = "block"
      expression  = "(ip.geoip.country in {\"CN\" \"IN\" \"RU\"})"
      description = "Expression to block countries"
      enabled     = true
    },
    # Block Bots
    {
      action      = "block"
      expression  = "(cf.client.bot) or (cf.threat_score gt 14)"
      description = "Expression to block bots determined by CF"
      enabled     = true
  }]
}
