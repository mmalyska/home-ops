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
