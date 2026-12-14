#!/usr/bin/env bash
# Tests of charts/workspace. Part 1 renders the two kinds of workspace and checks the fields that matter. Part 2 runs the
# rendered startup script with the real sshd on localhost, a throwaway key and stub secrets. Needs helm, yq, jq and
# OpenSSH, as in the dev-workstation image, and runs as a normal user. Run: bash .github/tests/workspace-chart.sh
#
# sshd always reads ~/.ssh/environment of the login user, so part 2 creates that link in the real home directory and
# removes it at the end. If the file exists already, part 2 is skipped (NOT RUN). Nothing else outside a temp directory changes.
# shellcheck disable=SC2016 # literal $ and backticks are test data, and jq and yq programs are single-quoted
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
T=$(mktemp -d)
fail=0
ok() { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: got '$2', want '$3'"; fi; }

real_home=$(getent passwd "$(id -u)" | cut -d: -f6)
env_link=$real_home/.ssh/environment
created_ssh_dir=false
owns_link=false
sshd_pid=
stop_sshd() {
    [ -n "$sshd_pid" ] && kill "$sshd_pid" 2>/dev/null && wait "$sshd_pid" 2>/dev/null
    sshd_pid=
}
# shellcheck disable=SC2329 # called by the trap
cleanup() {
    stop_sshd
    [ -S "$T/signing/agent.sock" ] && pkill -f "^ssh-agent -a $T/signing/agent.sock$"
    $owns_link && rm -f "$env_link"
    $created_ssh_dir && rmdir "$real_home/.ssh" 2>/dev/null
    rm -rf "$T"
}
trap cleanup EXIT

ssh-keygen -q -t ed25519 -N '' -C client -f "$T/client"
ssh-keygen -q -t ed25519 -N '' -C signing -f "$T/signkey"
cat >"$T/values.yaml" <<YAML
workspaces:
  - name: owner
    image: example.invalid/dev:1@sha256:0000000000000000000000000000000000000000000000000000000000000000
    authorizedKeys: ["$(cat "$T/client.pub")"]
    forwarding: local
    kubernetesAccess: true
    talosAccess: true
    bootstrap: true
    secrets: { bws: true }
    env: { REMOTE_WORKSPACE: "1" }
    service: { type: LoadBalancer, ip: 192.0.2.10, sourceRanges: [198.51.100.0/24] }
  - name: agent
    image: example.invalid/dev:1@sha256:0000000000000000000000000000000000000000000000000000000000000000
    replicas: 0
    authorizedKeys: ["$(cat "$T/client.pub")"]
    secrets: { env: true, signing: true }
    git: { configure: true, userName: Agent, userEmail: agent@example.invalid }
YAML

echo "== render"
helm template test "$ROOT/charts/workspace" -f "$T/values.yaml" >"$T/all.yaml" || { bad "helm template"; exit 1; }
get() { yq -r "select(.kind == \"$1\" and .metadata.name == \"$2\") | $3" "$T/all.yaml"; }
check "owner: selector equals the live one" "$(get Deployment ws-owner '.spec.selector.matchLabels | to_entries | .[] | .key + "=" + .value')" "app.kubernetes.io/instance=owner"
check "owner: strategy" "$(get Deployment ws-owner .spec.strategy.type)" "Recreate"
check "owner: claims" "$(get Deployment ws-owner '.spec.template.spec.volumes[] | select(.persistentVolumeClaim) | .persistentVolumeClaim.claimName' | paste -sd,)" "owner-home,owner-src"
check "owner: source range" "$(get Service owner-ssh '.spec.loadBalancerSourceRanges | join(",")')" "198.51.100.0/24"
check "owner: no NodePorts" "$(get Service owner-ssh .spec.allocateLoadBalancerNodePorts)" "false"
check "owner: signing volume is in memory" "$(get Deployment ws-owner '.spec.template.spec.volumes[] | select(.name == "signing") | .emptyDir.medium')" "Memory"
check "agent: Service type" "$(get Service agent-ssh .spec.type)" "ClusterIP"
check "agent: no ServiceAccount token" "$(get Deployment ws-agent .spec.template.spec.automountServiceAccountToken)" "false"
check "agent: replicas 0 is kept" "$(get Deployment ws-agent .spec.replicas)" "0"
check "agent: forwarding off" "$(get ConfigMap ws-agent .data.sshd_config | grep -cE '^Allow(Tcp|StreamLocal|Agent)Forwarding no$')" "3"
check "agent: signing key mode is 0440" "$(get Deployment ws-agent '.spec.template.spec.volumes[] | select(.name == "signing-src") | .secret.defaultMode')" "288"
check "no Coder variable" "$(grep -c 'CODER' "$T/all.yaml")" "0"
sed 's/^ClientAliveInterval 60$/ClientAliveInterval 61/' "$ROOT/charts/workspace/files/sshd_config" >"$T/sshd_config.changed"
cp -R "$ROOT/charts/workspace" "$T/chart" && cp "$T/sshd_config.changed" "$T/chart/files/sshd_config"
sum='select(.kind == "Deployment" and .metadata.name == "ws-owner") | .spec.template.metadata.annotations["checksum/config"]'
if [ "$(yq -r "$sum" "$T/all.yaml")" != "$(helm template test "$T/chart" -f "$T/values.yaml" | yq -r "$sum")" ]; then
    ok "a config change restarts the pod"
else
    bad "a config change restarts the pod"
fi

echo "== startup"
if [ -e "$env_link" ] || [ -L "$env_link" ]; then
    echo "NOT RUN startup: $env_link exists"
    exit "$fail"
fi
[ -d "$real_home/.ssh" ] || { mkdir -m 700 "$real_home/.ssh" && created_ssh_dir=true; }
port=$((20000 + RANDOM % 20000))
mkdir -p "$T/conf" "$T/signing" "$T/cache" "$T/home" "$T/bin"
# Same files as in the pod, with the paths, the port and the user replaced.
relocate() {
    sed -e "s#/etc/workspace#$T/conf#g" -e "s#/run/signing-src#$T/signing-src#g" -e "s#/run/signing#$T/signing#g" \
        -e "s#^cache_dir=/cache#cache_dir=$T/cache#" -e "s#/home/vscode#$T/home#g" -e "s#^AllowUsers vscode#AllowUsers $(id -un)#" \
        -e "s#^Port 2222#Port $port\nListenAddress 127.0.0.1#"
}
configure() { # workspace
    for f in startup.sh bootstrap.sh sshd_config authorized_keys; do
        get ConfigMap "ws-$1" ".data[\"$f\"]" | relocate >"$T/conf/$f"
    done
}
configure owner
jq -n --arg k "$(cat "$T/signkey")" '[{key:"SSH_SIGNING_KEY",value:$k},{key:"GITHUB_TOKEN",value:"dummy token $x `y` =z"},
  {key:"MULTI",value:"a\nb"},{key:"bad-name",value:"x"},{key:"PATH",value:"/nowhere"}]' >"$T/bws.json"
printf '#!/bin/sh\ncat "%s"\n' "$T/bws.json" >"$T/bin/bws"
printf '#!/bin/sh\necho "$*" >>"%s"\n' "$T/chezmoi.log" >"$T/bin/chezmoi"
printf '#!/bin/sh\necho "$*" >>"%s"\n' "$T/gh.log" >"$T/bin/gh"
chmod +x "$T/bin/"*
start() { # extra variables
    env -i PATH="$T/bin:$PATH" HOME="$T/home" LANG=C.UTF-8 XDG_CACHE_HOME=/cache KUBERNETES_SERVICE_HOST=192.0.2.1 \
        SSH_AUTH_SOCK="$T/signing/agent.sock" "$@" bash "$T/conf/startup.sh" >>"$T/log" 2>&1 &
    sshd_pid=$!
    for _ in $(seq 50); do
        ssh-keyscan -p "$port" 127.0.0.1 2>/dev/null | grep -q ed25519 && return 0
        sleep 0.2
    done
    bad "sshd did not start"
    sed 's/^/  log: /' "$T/log"
    exit 1
}
client() { ssh -F none -p "$port" -i "$T/client" -o IdentitiesOnly=yes -o BatchMode=yes -o UserKnownHostsFile="$T/known_hosts" -o StrictHostKeyChecking="$1" "$(id -un)@127.0.0.1" "${@:2}"; }

owner_env=(REMOTE_WORKSPACE=1 WORKSPACE_BOOTSTRAP=true BWS_ACCESS_TOKEN=dummy BWS_PROJECT_ID=dummy)
ln -s "$T/signing/environment" "$env_link" && owns_link=true
start "${owner_env[@]}"
client accept-new env >"$T/session" 2>"$T/session.err" || { bad "login"; cat "$T/session.err" "$T/log"; }
val() { sed -n "s/^$1=//p" "$T/session"; }
check "session: secret with special characters" "$(val GITHUB_TOKEN)" 'dummy token $x `y` =z'
check "session: image variable" "$(val XDG_CACHE_HOME)" "/cache"
check "session: pod variable" "$(val KUBERNETES_SERVICE_HOST)" "192.0.2.1"
check "session: workspace variable" "$(val REMOTE_WORKSPACE)" "1"
check "session: agent socket" "$(val SSH_AUTH_SOCK)" "$T/signing/agent.sock"
check "session: nothing that must be left out" "$(grep -cE '^(MULTI|bad-name|WORKSPACE_|SSH_SIGNING_KEY)' "$T/session")" "0"
check "session: PATH not replaced" "$(val PATH | grep -c nowhere)" "0"
check "signing key is in the agent" "$(client yes ssh-add -L | cut -d' ' -f2)" "$(cut -d' ' -f2 "$T/signkey.pub")"
check "signing key copy is deleted" "$(find "$T/signing" -name key | wc -l)" "0"
check "no secret outside the memory volume" "$(grep -rlF -e 'dummy token' -e 'OPENSSH PRIVATE KEY' "$T/home" "$T/cache" | grep -vc '/.ssh/sshd/host_ed25519$')" "0"
check "environment file is private" "$(stat -c %a "$T/signing/environment")" "600"
check "bootstrap ran" "$(cat "$T/chezmoi.log")" "init --apply --promptDefaults mmalyska/dotfiles"
echo data >"$T/upload"
echo "put $T/upload $T/uploaded" | sftp -q -F none -P "$port" -i "$T/client" -o IdentitiesOnly=yes -o BatchMode=yes -o UserKnownHostsFile="$T/known_hosts" -b - "$(id -un)@127.0.0.1" >/dev/null 2>&1
check "sftp" "$(cat "$T/uploaded" 2>/dev/null)" "data"
check "local forwarding" "$(client yes -o ExitOnForwardFailure=yes -W "127.0.0.1:$port" </dev/null 2>/dev/null | head -c 7)" "SSH-2.0"
if ssh -F none -p "$port" -i "$T/signkey" -o IdentitiesOnly=yes -o BatchMode=yes -o UserKnownHostsFile="$T/known_hosts" "$(id -un)@127.0.0.1" true 2>/dev/null; then
    bad "another key is refused"
else
    ok "another key is refused"
fi
for _ in 1 2 3 4 5; do client yes true; done
sleep 1
# shellcheck disable=SC2009 # pgrep cannot filter on the zombie state and a parent together
check "no zombies under sshd" "$(ps -o stat= --ppid "$sshd_pid" | grep -c '^Z')" "0"
stop_sshd
# SIGKILL, so that the agent leaves its socket behind as an OOM kill of the container does.
pkill -KILL -f "^ssh-agent -a $T/signing/agent.sock$"
start "${owner_env[@]}"
if client yes true; then ok "restart: same host key, stale agent socket replaced"; else bad "restart"; fi
check "restart: signing key is back" "$(client yes ssh-add -L | cut -d' ' -f2)" "$(cut -d' ' -f2 "$T/signkey.pub")"

echo "== startup, agent workspace"
stop_sshd
pkill -KILL -f "^ssh-agent -a $T/signing/agent.sock$"
configure agent
mkdir "$T/signing-src" && cp "$T/signkey" "$T/signing-src/SSH_SIGNING_KEY" && chmod 440 "$T/signing-src/SSH_SIGNING_KEY"
start GITHUB_TOKEN=dummy WORKSPACE_GIT_CONFIGURE=true WORKSPACE_GIT_USER_NAME=Agent WORKSPACE_GIT_USER_EMAIL=agent@example.invalid
check "login and token" "$(client yes 'echo $GITHUB_TOKEN')" "dummy"
check "signing key from the Secret" "$(client yes ssh-add -L | cut -d' ' -f2)" "$(cut -d' ' -f2 "$T/signkey.pub")"
check "git signs with it" "$(HOME=$T/home git config --global user.signingkey)" "key::$(cut -d' ' -f1,2 "$T/signkey.pub") signing"
check "git identity" "$(HOME=$T/home git config --global user.email)" "agent@example.invalid"
check "gh credential helper" "$(cat "$T/gh.log")" "auth setup-git"
check "forwarding is refused" "$(client yes -W "127.0.0.1:$port" </dev/null 2>/dev/null | wc -c)" "0"
exit "$fail"
