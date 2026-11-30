#!/usr/bin/env bash
# Checks the bootstrap helmfile (provision/talos/apps/helmfile.yaml) without a cluster:
#
#   1. render    `helmfile template` succeeds with CLUSTER_DIR set the way `task bootstrap` sets it
#   2. values    the settings the cluster cannot start without reach the charts (the apps are wrapper charts, so a
#                values file passed unwrapped is silently ignored)
#   3. versions  each release's chart version equals the dependency version in its ArgoCD app's Chart.yaml
#
#   check-bootstrap.sh
#
# Needs helmfile, helm and yq (all in the dev-workstation image) and network access to the chart repositories.
# Rendered output goes to a temp directory; set KEEP_TMP=1 to keep it. Exits non-zero if any check fails.
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(git -C "$here" rev-parse --show-toplevel)
helmfile_yaml="$root/provision/talos/apps/helmfile.yaml"
for tool in helmfile helm yq; do
  command -v "$tool" >/dev/null || {
    echo "check-bootstrap: $tool not found" >&2
    exit 2
  }
done

tmp=$(mktemp -d)
if [ "${KEEP_TMP:-0}" = 1 ]; then echo "check-bootstrap: output in $tmp"; else trap 'rm -rf "$tmp"' EXIT; fi
failed=0
pass() { printf '%-9s PASS  %s\n' "$1" "$2"; }
fail() {
  printf '%-9s FAIL  %s\n' "$1" "$2"
  failed=1
}

# 1. render
if CLUSTER_DIR="$root/cluster" helmfile --quiet --file "$helmfile_yaml" template >"$tmp/out.yaml" 2>"$tmp/err.txt"; then
  pass render "helmfile template"
else
  fail render "helmfile template:"
  sed 's/^/    /' "$tmp/err.txt"
  exit 1
fi

# 2. values: <check name> <expected> <yq expression on the rendered output>
expect() {
  local got
  got=$(yq -N "$3" "$tmp/out.yaml" 2>/dev/null | head -n1)
  if [ "$got" = "$2" ]; then pass values "$1 = $2"; else fail values "$1: want '$2', got '${got:-<missing>}'"; fi
}
cfg='select(.kind == "ConfigMap" and .metadata.name == "cilium-config") | .data'
agent_env='select(.kind == "DaemonSet" and .metadata.name == "cilium") | .spec.template.spec.containers[0].env[]'
expect "cilium kube-proxy-replacement" true "$cfg | .[\"kube-proxy-replacement\"]"
expect "cilium ipam" kubernetes "$cfg | .ipam"
expect "cilium API host" localhost "$agent_env | select(.name == \"KUBERNETES_SERVICE_HOST\") | .value"
expect "cilium API port" 7445 "$agent_env | select(.name == \"KUBERNETES_SERVICE_PORT\") | .value"
expect "cilium hubble TLS (certgen, cert-manager is not installed yet)" hubble-generate-certs \
  'select(.kind == "CronJob") | .metadata.name'
expect "coredns service IP" 10.96.0.10 'select(.kind == "Service" and .metadata.name == "kube-dns") | .spec.clusterIP'
expect "kubelet-csr-approver bypass DNS" true \
  'select(.kind == "Deployment" and .metadata.name == "kubelet-csr-approver") | .spec.template.spec.containers[0].env[] | select(.name == "BYPASS_DNS_RESOLUTION") | .value'

# 3. versions: release name -> app folder, the same map as provision/talos/apps/app-values.yaml.gotmpl
declare -A apps=([cilium]=core/cilium [coredns]=system/coredns [kubelet-csr-approver]=system/kubelet-csr-approver)
for release in "${!apps[@]}"; do
  want=$(yq ".dependencies[] | select(.name == \"$release\") | .version" "$root/cluster/apps/${apps[$release]}/Chart.yaml")
  got=$(yq ".releases[] | select(.name == \"$release\") | .version" "$helmfile_yaml")
  if [ -n "$want" ] && [ "$want" = "$got" ]; then
    pass versions "$release $got"
  else
    fail versions "$release: helmfile '${got:-<missing>}', cluster/apps/${apps[$release]}/Chart.yaml '${want:-<missing>}'"
  fi
done

exit "$failed"
