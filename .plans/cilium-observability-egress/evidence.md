# Evidence: Cilium observability, egress control and a Tetragon pilot

Facts the plan rests on. Names and numbers only; no secret values, no private domain.

## Phase 1 live check (2026-11-30, after #6522)

Read-only, through the API server's service proxy to Prometheus and Loki.

| Item                               | Result                                                                                                                                                                 |
| ---------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Agent rollout                      | All four agents updated and ready about one minute after the merge                                                                                                     |
| Prometheus targets                 | 14 up: `cilium-agent`, `cilium-envoy`, `hubble-metrics` on mc1, mc2, mc3, nv1; `cilium-operator` x2; plus `hubble-relay` once it ran                                   |
| ServiceMonitors                    | `cilium-agent`, `cilium-envoy`, `cilium-operator`, `hubble`, `hubble-relay`                                                                                            |
| Dashboard ConfigMaps               | `cilium-dashboard`, `cilium-operator-dashboard`, `hubble-dashboard`, `hubble-dns-namespace`, `hubble-l7-http-metrics-by-workload`, `hubble-network-overview-namespace` |
| Series by job                      | `cilium-envoy` 7859, `cilium-agent` 6195, `hubble-metrics` 2406, `cilium-operator` 978 (about 17.4k of 216k head series)                                               |
| Hubble metric names                | 10; largest `hubble_tcp_flags_total` 662, `hubble_flows_processed_total` 631                                                                                           |
| Drops                              | `VLAN_FILTERED` on ingress on every node: mc1 4.4/s, mc2 1.5/s, mc3 4.7/s, nv1 1.6/s; `UNSUPPORTED_L3_PROTOCOL` 0.18/s                                                 |
| Alerts during the relay failure    | `KubeJobFailed`, `KubePodCrashLooping`, `KubePodNotReady`, `KubeDeploymentReplicasMismatch`, `KubeDeploymentRolloutStuck` reached pending; none fired before the fix   |
| Grafana dashboards rendered        | NOT RUN: Grafana needs a login                                                                                                                                         |
| `hubble observe` through the relay | NOT RUN: needs the owner's port-forward                                                                                                                                |

## Hubble CA failure and replacement (2026-11-30)

- `certgen` v0.4.14 log (from Loki): `CA certificate "Cilium CA" expires at 2027-11-21T22:32:00Z, which is before the
requested validity of 8760h0m0s`. The Job runs with `--ca-reuse-secret` and
  `--ca-enforce-validity-throughout-leaves-duration=true`; CA validity 26280h (3 years), leaf 8760h (1 year).
- Renewal CronJob `hubble-generate-certs`, schedule `0 0 1 */4 *`, last good run 2026-09-01.
- After the owner's consent and backup: Secret `cilium-ca` and Job `hubble-generate-certs-4aec0f5f6b` deleted; the
  recreated Job logged a new CA (26280h) and stored `hubble-server-certs` (updated) and `hubble-relay-client-certs`
  (created). Relay log: `Connected` with `tls=true` to mc1, mc2, mc3 and nv1 within a second of start; no agent restart.

## `hubble observe --verdict DROPPED --last 100` (owner, 2026-11-30 20:39-20:40)

Run by the owner through `cilium hubble port-forward`; summarised here (no MAC addresses kept).

- **Almost every drop is `VLAN traffic disallowed by VLAN filter`**: broadcast and multicast frames tagged for other
  VLANs, all from the UCG-Max side, none addressed to the cluster:
  - UniFi device discovery, UDP 10001 to 255.255.255.255, from the gateways 192.168.10.1, .40.1, .50.1 and .60.1
  - mDNS (224.0.0.251 and ff02::fb, port 5353) from the same gateways, their IPv6 ULA addresses and one host on
    VLAN 50, reflected per VLAN
  - IPv6 router solicitations and advertisements (ff02::1, ff02::2) and plain Ethernet broadcasts from a few MACs
  - Spotify Connect discovery (UDP 57621) from a host on the Trusted network
- Conclusion: the node switch ports carry VLAN 48 untagged (native) and **every other VLAN tagged** (Trusted as VLAN 1,
  IoT 40, Servers 50, Guest 60). Nothing in the cluster uses a tagged VLAN: Talos has no VLAN links, and the Multus
  `vlan48` macvlans sit on untagged `eth0`. Cilium drops the tagged frames, so the effect today is only noise
  (1.5 to 4.7 packets/s per node).
- Security note: a trunk that passes all VLANs lets anything with `NET_ADMIN` on a node (a privileged or host-network
  pod) create a VLAN sub-interface and reach IoT or Guest directly at layer 2, without passing the UCG-Max firewall.
- **`Unsupported L3 protocol`** (3 of 100): IPv6 link-local mDNS or router solicitations from pods whose Cilium
  interface has no IPv6 (IPv6 is off in Cilium): `home-assistant` (`ha-home-assistant`), `esphome` (`ha-esphome`) and
  `hubble-relay` at start. Harmless: Home Assistant and ESPHome do mDNS on their macvlan `net1`.
- No drop from a policy verdict appeared in this sample.

## Switch ports: tagged VLANs blocked (2026-11-30)

The owner set Native VLAN Cluster (48) and Tagged VLAN Management "Block All" on USW Flex 2.5G 8 ports 1 (mc1),
2 (mc2), 3 (mc3) and 4 (nv1), no port profile. Port mapping from unpoller client metrics (`sw_name`, `sw_port`).

| Node | `VLAN_FILTERED` drops per minute before | After                  |
| ---- | --------------------------------------- | ---------------------- |
| mc1  | 350-600                                 | 0 from about 20:52 UTC |
| mc2  | 110-160                                 | 0 from about 20:57 UTC |
| mc3  | 360-630                                 | 0 from about 20:57 UTC |
| nv1  | 105-155                                 | 0 from about 20:57 UTC |

- The change takes about two minutes to reach the switch after saving (UniFi provisioning); mc1 still showed the
  old rate right after the save.
- After the change: all four nodes Ready; all six Multus macvlan pods (AdGuard primary and replica, ESPHome, Home
  Assistant, Matter server, Music Assistant) Ready with no restarts; UniFi still sees the macvlan addresses on the
  node ports in VLAN 48; no Cilium or node-exporter target down; no new alert.
- Remaining drops are the harmless IPv6 `UNSUPPORTED_L3_PROTOCOL` from pods (see above).

## Phase 1c live check (2026-11-30, after #6526)

| Item                                               | Result                                                                                                                                                                                                                     |
| -------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| ArgoCD                                             | cilium synced at 21:39 UTC; cert-manager and prometheus-stack Synced and Healthy on the merge commit                                                                                                                       |
| Issuers                                            | `hubble-selfsigned`, `hubble-ca-issuer` Ready                                                                                                                                                                              |
| `hubble-ca`                                        | Ready; not after 2036-11-27, renewal 2035-11-28                                                                                                                                                                            |
| `hubble-server-certs`, `hubble-relay-client-certs` | Ready; not after 2027-11-30, renewal 2027-08-01 (two thirds)                                                                                                                                                               |
| Restarts                                           | none: agents and relay are the pods from 20:21 UTC, 0 restarts                                                                                                                                                             |
| Relay                                              | no log lines after the switch; peer connections IDLE (normal without a client, READY during earlier `hubble observe`); the owner's `hubble observe --last 5` returned flows from several nodes, so the new handshakes work |
| cert-manager metrics                               | `up{job="cert-manager"}` = 1; 12 certificates, each with its own `namespace` (`honorLabels`)                                                                                                                               |
| Alert rules                                        | `cert-manager.certificates` loaded (4 rules); nearest expiry `bitwarden-tls-certs` at 33 days, renewed by cert-manager at 30                                                                                               |
| Cleanup (owner)                                    | CronJob, Jobs, ServiceAccount, Role, RoleBinding `hubble-generate-certs` and Secret `cilium-ca` deleted; cilium app Synced and Healthy                                                                                     |
| Side note                                          | the prometheus-stack sync replaced the Grafana pod although only a PrometheusRule was added; not investigated                                                                                                              |

## Phase 1b live check (2026-11-30, after #6528 and #6529)

| Item                            | Result                                                                                                                                                                                            |
| ------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| ArgoCD                          | `cilium` and `hubble-ui` Synced and Healthy                                                                                                                                                       |
| `hubble-ui` pod                 | 2/2 Running on mc3 (off nv1)                                                                                                                                                                      |
| ExternalSecret `hubble-ui-oidc` | `SecretSynced`                                                                                                                                                                                    |
| HTTPRoute, SecurityPolicy       | Accepted by `envoy-internal`                                                                                                                                                                      |
| Unauthenticated request         | 302 to Keycloak (`client_id=hubble-ui`, callback `/oauth2/callback`, PKCE); `/api/` likewise; a bogus Bearer token is also sent to sign-in                                                        |
| DNS                             | AdGuard record to 192.168.48.21; no Cloudflare record (only adguard-dns processed the route)                                                                                                      |
| Startup                         | Envoy Gateway briefly set a 500 response (Service and Secret not there yet) and the proxies failed 4 JWKS fetches with `cluster ... is not configured`, all at the merge second; none after       |
| First sign-in                   | `RBAC: access denied`: the token had no `groups` claim; `hubble-admins` is a client role, in `resource_access.hubble-ui.roles` (seen with Keycloak Clients, `hubble-ui`, Client scopes, Evaluate) |
| After #6529                     | the rule checks `resource_access.hubble-ui.roles`; the owner signed in and sees flows                                                                                                             |
| Access logs                     | `envoy-internal` access logs go to the telemetry sink, not the pod logs, so the denial reason was not visible in-cluster                                                                          |

## Phase 2 live check (2026-12-01, after #6538)

Read-only, from the agent's session (Hubble relay port-forward and gateway requests with the owner's consent).

| Item                         | Result                                                                                                                                        |
| ---------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------- |
| Proxy retries (task 2.0)     | after #6537 and the agent restart, every agent's start-up log shows `http-retry-count='0'`                                                    |
| ArgoCD, CNP                  | `litellm` Synced and Healthy at the merge commit; CNP `litellm-l7-visibility` condition Valid ("Policy validation succeeded")                 |
| Agent and Envoy on mc3       | CNP imported at 10:46:21, listener `cilium-http-ingress:19124` added and ACKed, Envoy access log connected at 10:46:40; no warnings or errors |
| Hubble L7 records            | 10:51-11:05: 56 Prometheus scrapes as HTTP request/response pairs; gateway `/health/liveliness` 200 and keyless chat 401 from `envoy-gateway` |
| Kubelet probes               | not proxied (host identity, L3/L4 only); pod Ready, 0 restarts                                                                                |
| Drops in `ai`                | 0 in the 14-minute recording                                                                                                                  |
| Real client traffic          | 11:31: 9 chat completions, 4 embeddings, 1 model list, all 200; 1 `GET /v1/props` 404 (a llama.cpp endpoint LiteLLM does not have)            |
| Client address               | every request logged from 10.244.2.106 (mc3 `CiliumInternalIP`); before: Hermes 10.244.2.188, Honcho 10.244.2.127 and .114                    |
| Hubble retention             | the relay buffer was full (16,380 flows at about 400/s), so flows are kept for about a minute; the 11:31 burst was gone by 11:35              |
| Long streaming, Lingarr-size | not run: needs a virtual key; phase dropped before normal use covered it                                                                      |

## Task 1.11 live check (2026-12-01, after #6541)

| Item                       | Result                                                                                                     |
| -------------------------- | ---------------------------------------------------------------------------------------------------------- |
| ArgoCD, ServiceMonitor     | `cilium` Synced and Healthy at the merge commit; `cilium-envoy` ServiceMonitor carries the keep rule       |
| Series, `job=cilium-envoy` | 261 at 12:13 UTC, 90 s after the merge (8,211 before): 64-68 per node, plus the `count:up1` recording rule |
| Samples per scrape         | about 1,960-2,045 scraped per target, 59-63 kept after metric relabelling                                  |
| Target health              | `up{job="cilium-envoy"}` = 1 on mc1, mc2, mc3 and nv1                                                      |
| Other names                | none besides `envoy_server_*`, `envoy_cilium_*`, `up`, `scrape_*` and `count:up1`                          |
| Estimate vs result         | the 278 counted before the merge included mc3's `envoy_cilium_*` series for the removed L7 listener        |

## Task 1.8 live check (2026-12-15, after #6725, #6726, #6727 and #6728)

Read-only, from the dev workspace (relay Service, Loki and Prometheus by service name; no port-forward).

| Item                         | Result                                                                                                                                     |
| ---------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------ |
| Merges, ArgoCD               | #6727 15:21:37, #6725 15:22:04, #6726 15:22:45, #6728 15:29:45 UTC; every app Synced and Healthy at its merge commit                       |
| Agent roll (#6726)           | all four agents restarted in about 90 s; only `cilium-health` socket refusals during start-up, none after 15:23:27                         |
| DNS-visibility CNPs (#6725)  | Valid in `dev-workspace`, `agent-workspaces` and `ai`; DNS from the dev workspace works; `hubble observe --protocol dns` shows query names |
| Exporter                     | `Configuring Hubble event exporter` with `flowLogName=egress-survey` on every agent; no `Failed to parse dynamic exporter config`          |
| LiteLLM                      | no error in its log after the merge; exported egress: `openrouter.ai` 443, Dragonfly 6379, Postgres 5432, `llama-server` 8080, CoreDNS 53  |
| Volume, first filter (#6726) | 6,485 lines, 6.7 MB in 5 minutes (about 1.9 GB a day), 89 % from mc3; mostly L7 DNS records, DNS proxy redirects and TCP state changes     |
| Filter reload (#6728)        | agents logged `Configuring Hubble event exporter` 15:30:27-15:31:04 with no restart; last trace event 15:31:02 (mc1, before its reload)    |
| Volume, policy verdicts      | 15:31:05-15:32:34 (89 s): 23 lines, 15.5 KB (about 175 B/s, about 15 MB a day), 0 trace events; mostly the dev workspace (this session)    |
| Loki total ingest, context   | `loki_distributor_bytes_received_total`: about 985 MiB in the 24 h before the export                                                       |
| Alloy on nv1 (#6727)         | DaemonSet 4/4; Loki has lines from nv1 pods (cilium agent, Alloy, node-feature-discovery, node-exporter)                                   |

### Volume, 24 h (read 2026-12-17)

Window 2026-12-15T15:31:05Z to 2026-12-16T15:31:05Z, the first 24 h after the #6728 filter. Loki
`bytes_over_time` and `count_over_time` on `{namespace="kube-system", container="cilium-agent"} |= `"flow":``.

| Item                      | Result                                                                                           |
| ------------------------- | ------------------------------------------------------------------------------------------------ |
| Bytes                     | 8,715,804 (8.3 MiB): mc1 0.69 MB, mc2 1.77 MB, mc3 6.26 MB, nv1 none (no surveyed pod there)     |
| Lines                     | 13,843 (about 630 B a line): `dev-workspace` 9,983, `agent-workspaces` 2,288, `ai` 1,572         |
| Flow types                | all 13,843 `L3_L4`; 0 lines with `trace_observation_point`                                       |
| Share of Loki ingest      | 597 MiB in the same 24 h (`loki_distributor_bytes_received_total`), so the export is about 1.4 % |
| Following 24 h, for scale | to 2026-12-17 12:18 UTC: 5.7 MB, 10,274 lines                                                    |
| Agents                    | 0 restarts since 2026-12-15 15:23; no `Failed to parse dynamic exporter config` in the window    |
| Projection to `end`       | about 6-9 MB a day, about 100-120 MB for the whole survey to 2026-12-30T00:00Z                   |
