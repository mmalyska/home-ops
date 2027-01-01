#!/usr/bin/env bash
# Tests for scripts/pki-parity.sh: legacy live configs (v1.13 contract) against the rendered PKI documents.
source "$(dirname "$0")/lib.sh"
SCRIPTS="$(cd "$(dirname "$0")/../scripts" && pwd)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/rendered" "$TMP/live"

talosctl gen secrets -o "$TMP/secrets.yaml" >/dev/null 2>&1
export SECRETS_FILE="$TMP/secrets.yaml"
export KUBERNETES_VERSION=v1.35.9 TALOS_VERSION=v1.14.2
export TALHELPER_CLUSTERDOMAIN=cluster.test TALHELPER_CLUSTERENDPOINTIP=192.0.2.1
export TALHELPER_UPSMONHOST=ups.test TALHELPER_UPSMONUSER=upsuser TALHELPER_UPSMONPASSWD=upspass
export TALHELPER_CLUSTERNAME="$(printf 'A%.0s' $(seq 43))=" TALHELPER_CLUSTERSECRET="$(printf 'B%.0s' $(seq 43))="
export TALHELPER_AESCBCENCYPTIONKEY="$(yq '.secrets.secretboxencryptionsecret' "$TMP/secrets.yaml")"

# the "live" side: what the nodes run today, the legacy fields from the v1.13 contract
for pair in "mc1 controlplane" "nv1 worker"; do
  set -- $pair
  talosctl gen config home https://cluster.test:6443 --with-secrets "$TMP/secrets.yaml" --talos-version v1.13 --kubernetes-version "$KUBERNETES_VERSION" --output-types "$2" --with-docs=false --with-examples=false -o "$TMP/live/$1.yaml" --force >/dev/null 2>&1
  "$SCRIPTS/render.sh" "$1" "$TMP/rendered/home-$1.yaml" >/dev/null 2>&1
done
run() { RENDERED_DIR="$TMP/rendered" LIVE_DIR="$TMP/live" "$SCRIPTS/pki-parity.sh" "$@"; }

echo "-- legacy fields on the node, documents in the repo"
assert_ok "a control plane with the same values passes" run mc1
out="$(run mc1)"
assert_eq "12" "$(echo "$out" | grep -c ' ok$')" "all twelve control plane fields compare equal (all CA certificates, etcd CA, key name and provider list included)"
assert_eq "mc1: aescbc absent" "$(echo "$out" | grep absent)" "only the aescbc field is absent on a control plane, as expected"
assert_ok "a worker with the same values passes" run nv1
out="$(run nv1)"
assert_contains "$out" "nv1: ca_crt ok" "the worker CA certificate equals the accepted CA"
assert_contains "$out" "nv1: ca_key absent" "a worker has no CA key on either side"
assert_contains "$out" "nv1: etcd_ca_crt absent" "a worker has no etcd CA on either side"

echo "-- documents on the node too (after the rollout)"
cp "$TMP/rendered/home-mc1.yaml" "$TMP/live/mc1.yaml"
assert_ok "documents against documents pass" run mc1
assert_eq "12" "$(run mc1 | grep -c ' ok$')" "documents against documents compare all twelve fields, not vacuously"

echo "-- the etcd CA: legacy cluster.etcd.ca on the node, EtcdCAConfig in the repo (the Talos 1.15 contract)"
cp "$TMP/rendered/home-mc1.yaml" "$TMP/rendered-legacy-mc1.yaml"
crt="$(yq -N 'select(.machine != null) | .cluster.etcd.ca.crt | @base64d' "$TMP/rendered/home-mc1.yaml")"
key="$(yq -N 'select(.machine != null) | .cluster.etcd.ca.key | @base64d' "$TMP/rendered/home-mc1.yaml")"
assert_contains "$crt" "BEGIN CERTIFICATE" "the rendered legacy config carries an etcd CA certificate (test precondition)"
yq -i 'del(select(.machine != null) | .cluster.etcd.ca)' "$TMP/rendered/home-mc1.yaml"
CRT="$crt" KEY="$key" yq -n '.apiVersion = "v1alpha1" | .kind = "EtcdCAConfig" | .issuingCA.cert = strenv(CRT) | .issuingCA.key = strenv(KEY)' > "$TMP/etcdca.yaml"
printf -- '---\n' >> "$TMP/rendered/home-mc1.yaml"; cat "$TMP/etcdca.yaml" >> "$TMP/rendered/home-mc1.yaml"
out="$(run mc1 2>&1)"
assert_ok "the same etcd CA moved to EtcdCAConfig passes" run mc1
for f in etcd_ca_crt etcd_ca_key etcd_ca_certs; do assert_contains "$out" "mc1: $f ok" "$f compares the legacy field with the document"; done
cp "$TMP/rendered/home-mc1.yaml" "$TMP/rendered-doc-mc1.yaml"
yq -i '(select(.kind == "EtcdCAConfig") | .acceptedCAs) = ["an extra accepted etcd CA"]' "$TMP/rendered/home-mc1.yaml"
assert_contains "$(run mc1 2>&1 || true)" "mc1: etcd_ca_certs DIFFERS" "an extra accepted etcd CA in the repo is a difference"
assert_contains "$(run mc1 2>&1 || true)" "mc1: etcd_ca_crt ok" "the issuing certificate alone does not see it (why etcd_ca_certs exists)"
cp "$TMP/rendered-doc-mc1.yaml" "$TMP/rendered/home-mc1.yaml"
talosctl gen secrets -o "$TMP/other-secrets.yaml" >/dev/null 2>&1
OKEY="$(yq '.certs.etcd.key | @base64d' "$TMP/other-secrets.yaml")" yq -i '(select(.kind == "EtcdCAConfig") | .issuingCA.key) = strenv(OKEY)' "$TMP/rendered/home-mc1.yaml"
assert_fails "a different etcd CA key in the repo fails" run mc1
assert_contains "$(run mc1 2>&1 || true)" "mc1: etcd_ca_key DIFFERS" "the changed etcd CA key is named"
cp "$TMP/rendered-doc-mc1.yaml" "$TMP/rendered/home-mc1.yaml"
yq -i 'select(.kind != "EtcdCAConfig")' "$TMP/rendered/home-mc1.yaml"
assert_fails "a repo config with no etcd CA at all fails" run mc1
assert_contains "$(run mc1 2>&1 || true)" "mc1: etcd_ca_crt DIFFERS" "an etcd CA missing from the repo is a difference"
cp "$TMP/live/mc1.yaml" "$TMP/keep-live.yaml"
yq -i 'del(select(.machine != null) | .cluster.etcd.ca)' "$TMP/live/mc1.yaml"
assert_contains "$(run mc1 2>&1 || true)" "mc1: etcd_ca_crt MISSING" "no etcd CA on either side of a control plane is MISSING, not absent"
cp "$TMP/keep-live.yaml" "$TMP/live/mc1.yaml"
cp "$TMP/rendered-legacy-mc1.yaml" "$TMP/rendered/home-mc1.yaml"

echo "-- a difference is found"
cp "$TMP/live/mc1.yaml" "$TMP/keep.yaml"
yq -i '(select(.kind == "KubeAPIServerCAConfig") | .issuingCA.cert) |= sub("A", "B")' "$TMP/live/mc1.yaml"
assert_fails "a changed CA certificate fails" run mc1
assert_contains "$(run mc1 2>&1 || true)" "mc1: ca_crt DIFFERS" "the changed field is named"
cp "$TMP/keep.yaml" "$TMP/live/mc1.yaml"
yq -i '(select(.kind == "KubeAPIServerCAConfig") | .acceptedCAs) += ["an extra accepted CA"]' "$TMP/live/mc1.yaml"
assert_contains "$(run mc1 2>&1 || true)" "mc1: ca_certs DIFFERS" "an extra accepted CA on the node is a difference"
assert_contains "$(run mc1 2>&1 || true)" "mc1: ca_crt ok" "the single-certificate field alone does not see it (why ca_certs exists)"
cp "$TMP/keep.yaml" "$TMP/live/mc1.yaml"
yq -i '(select(.machine != null) | .cluster.acceptedCAs) = [{"crt": "YW4gZXh0cmEgQ0E="}]' "$TMP/live/mc1.yaml"
assert_contains "$(run mc1 2>&1 || true)" "mc1: ca_certs DIFFERS" "an extra legacy cluster.acceptedCAs entry on the node is a difference"
cp "$TMP/keep.yaml" "$TMP/live/mc1.yaml"
yq -i 'select(.kind != "KubeAggregatorCAConfig")' "$TMP/live/mc1.yaml"
assert_contains "$(run mc1 2>&1 || true)" "mc1: aggregator_crt DIFFERS" "a missing document is a difference"
cp "$TMP/keep.yaml" "$TMP/live/mc1.yaml"
yq -i '(select(.kind == "KubeEtcdEncryptionConfig") | .config.resources[0].providers[0].secretbox.keys[0].secret) = "AAAA"' "$TMP/live/mc1.yaml"
assert_contains "$(run mc1 2>&1 || true)" "mc1: etcd_encryption_secret DIFFERS" "a changed etcd encryption secret is a difference"

echo "-- the encryption layout is compared, not just the secret"
cp "$TMP/keep.yaml" "$TMP/live/mc1.yaml"
yq -i '(select(.kind == "KubeEtcdEncryptionConfig") | .config.resources[0].providers[0].secretbox.keys[0].name) = "key9"' "$TMP/live/mc1.yaml"
assert_fails "a renamed etcd encryption key fails" run mc1
assert_contains "$(run mc1 2>&1 || true)" "mc1: etcd_key_name DIFFERS" "the renamed key is named"
cp "$TMP/keep.yaml" "$TMP/live/mc1.yaml"
yq -i '(select(.kind == "KubeEtcdEncryptionConfig") | .config.resources[0].providers) |= [.[0]]' "$TMP/live/mc1.yaml"
assert_contains "$(run mc1 2>&1 || true)" "mc1: etcd_providers DIFFERS" "a dropped identity fallback is a difference"
cp "$TMP/keep.yaml" "$TMP/live/mc1.yaml"
yq -i '(select(.machine != null) | .cluster.aescbcEncryptionSecret) = "AAAA"' "$TMP/live/mc1.yaml"
yq -i 'select(.kind != "KubeEtcdEncryptionConfig")' "$TMP/live/mc1.yaml"
assert_contains "$(run mc1 2>&1 || true)" "mc1: aescbc DIFFERS" "a legacy aescbc secret on the node is a difference"
echo "-- missing data is a failure, not a pass"
cp "$TMP/keep.yaml" "$TMP/live/mc1.yaml"
mkdir -p "$TMP/empty-live" "$TMP/empty-rendered"
assert_fails "missing config files fail instead of printing absent" env RENDERED_DIR="$TMP/empty-rendered" LIVE_DIR="$TMP/empty-live" "$SCRIPTS/pki-parity.sh" mc1
printf 'machine: {}\n' > "$TMP/empty-live/mc1.yaml"; cp "$TMP/empty-live/mc1.yaml" "$TMP/empty-rendered/home-mc1.yaml"
assert_fails "configs with no PKI at all fail on a control plane" env RENDERED_DIR="$TMP/empty-rendered" LIVE_DIR="$TMP/empty-live" "$SCRIPTS/pki-parity.sh" mc1
assert_contains "$(env RENDERED_DIR="$TMP/empty-rendered" LIVE_DIR="$TMP/empty-live" "$SCRIPTS/pki-parity.sh" mc1 2>&1 || true)" "mc1: ca_crt MISSING" "an unexpectedly absent field is named MISSING"
printf 'machine: {}\n' > "$TMP/empty-live/nv1.yaml"; cp "$TMP/empty-live/nv1.yaml" "$TMP/empty-rendered/home-nv1.yaml"
assert_fails "a worker with no CA at all fails" env RENDERED_DIR="$TMP/empty-rendered" LIVE_DIR="$TMP/empty-live" "$SCRIPTS/pki-parity.sh" nv1

echo "-- no value is ever printed"
cp "$TMP/keep.yaml" "$TMP/live/mc1.yaml"
all="$(run mc1 2>&1; run nv1 2>&1)"
assert_not_contains "$all" "BEGIN" "no PEM marker in the output"
assert_not_contains "$all" "$(yq '.certs.etcd.key' "$TMP/secrets.yaml" | head -c 40)" "the etcd CA key is not in the output"
assert_not_contains "$all" "$TALHELPER_AESCBCENCYPTIONKEY" "the etcd encryption secret is not in the output"
assert_fails "an unknown node is rejected" run nope
finish
