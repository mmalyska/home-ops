#!/usr/bin/env bash
# Start of a workspace pod: loads secrets, prepares the home volume and ends as sshd, the pod's main process.
# Settings come from WORKSPACE_* variables (templates/deployment.yaml). A failing step is logged and skipped, because sshd
# is the only way into the pod. No secret is printed or written to a disk: /run/signing is a memory volume.
set -u
umask 077

conf_dir=/etc/workspace
run_dir=/run/signing
signing_secret=/run/signing-src/SSH_SIGNING_KEY
cache_dir=/cache

log() { echo "workspace: $*"; }

# Exports the secrets of the workspace's BWS project, read once per pod start. Skipped: the signing key (it lives only in
# the ssh-agent), multi-line values, invalid names, and names that would break the pod.
load_bws() {
    local json entry
    [ -n "${BWS_ACCESS_TOKEN:-}" ] && [ -n "${BWS_PROJECT_ID:-}" ] || return 0
    # bws caches its login in ~/.config/bws/state. The link keeps that off the home volume and its backup. No bws config
    # file: once one exists, bws ignores its default server settings and every call fails.
    mkdir -p "$cache_dir/bws/state" "$HOME/.config/bws"
    [ -L "$HOME/.config/bws/state" ] || rm -rf "$HOME/.config/bws/state"
    ln -sfn "$cache_dir/bws/state" "$HOME/.config/bws/state" || log "could not link the bws state to $cache_dir"
    if ! json=$(timeout 30 bws secret list "$BWS_PROJECT_ID" -o json 2>/dev/null) ||
        ! jq -e 'type == "array"' <<<"$json" >/dev/null 2>&1; then
        log "could not read the BWS project; continuing without its secrets"
        return 0
    fi
    while IFS= read -r -d '' entry; do
        export "${entry%%=*}=${entry#*=}"
    done < <(jq -j '.[]
        | select(.key | test("^[A-Za-z_][A-Za-z0-9_]*$"))
        | select(.key | test("^(SSH_SIGNING_KEY|PATH|HOME|PWD|SHELL|USER|LOGNAME|IFS|BASH_ENV|ENV|LD_.*|BWS_.*|WORKSPACE_.*)$") | not)
        | select(.value | contains("\n") | not)
        | .key + "=" + .value + "\u0000"' <<<"$json")
    jq -r '.[] | select(.key == "SSH_SIGNING_KEY") | .value' <<<"$json" >"$run_dir/key"
}

# Loads the signing key into an ssh-agent and deletes the copy. The memory volume outlives a container restart, so a socket
# can be left from an agent that died: ssh-add -l exits 2 when nothing answers.
load_signing_key() {
    if [ -s "$signing_secret" ]; then cat "$signing_secret" >"$run_dir/key"; fi
    ssh-add -l >/dev/null 2>&1
    if [ $? -eq 2 ]; then
        rm -f "$SSH_AUTH_SOCK"
        ssh-agent -a "$SSH_AUTH_SOCK" >/dev/null || log "ssh-agent did not start"
    fi
    if [ ! -s "$run_dir/key" ]; then
        log "no signing key configured"
    elif ssh-add "$run_dir/key" >/dev/null 2>&1; then
        log "signing key loaded into the ssh-agent"
    else
        log "signing key found, but ssh-add failed"
    fi
    rm -f "$run_dir/key"
}

# Idempotent: rewrites the same settings in ~/.gitconfig at every start.
configure_git() {
    local pub
    [ -n "${WORKSPACE_GIT_USER_NAME:-}" ] && git config --global user.name "$WORKSPACE_GIT_USER_NAME"
    [ -n "${WORKSPACE_GIT_USER_EMAIL:-}" ] && git config --global user.email "$WORKSPACE_GIT_USER_EMAIL"
    # An empty agent prints a sentence to stdout, so only a real public key line counts.
    pub=$(ssh-add -L 2>/dev/null | grep -m1 -E '^(ssh|ecdsa|sk)-')
    if [ -n "$pub" ]; then
        git config --global gpg.format ssh
        git config --global user.signingkey "key::$pub"
        git config --global commit.gpgsign true
        git config --global tag.gpgsign true
    fi
    if [ -n "${GITHUB_TOKEN:-}" ]; then
        gh auth setup-git >/dev/null 2>&1 || log "gh auth setup-git failed"
        git config --global --unset-all 'url.https://github.com/.insteadOf' 2>/dev/null
        git config --global --add 'url.https://github.com/.insteadOf' 'git@github.com:'
        git config --global --add 'url.https://github.com/.insteadOf' 'ssh://git@github.com/'
    fi
}

# sshd gives a login a fresh environment, so the pod's variables go to a file on the memory volume that sshd reads
# (PermitUserEnvironment). Everything is passed on, the image's cache paths included, except what a login sets itself.
write_session_environment() {
    local entry name
    mkdir -p "$HOME/.ssh"
    while IFS= read -r -d '' entry; do
        name=${entry%%=*}
        [[ $name =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue
        case $name in
        HOME | PATH | PWD | OLDPWD | SHLVL | HOSTNAME | SHELL | USER | LOGNAME | TERM | _ | WORKSPACE_*) continue ;;
        esac
        case $entry in *$'\n'*) continue ;; esac
        printf '%s\n' "$entry"
    done < <(env -0) >"$run_dir/environment"
    ln -sfn "$run_dir/environment" "$HOME/.ssh/environment"
}

# Fill an empty home volume. Existing files are left alone.
cp -Rn /etc/skel/. "$HOME"/ 2>/dev/null

rm -f "$run_dir/key"
load_bws
load_signing_key
[ "${WORKSPACE_GIT_CONFIGURE:-false}" = true ] && configure_git
write_session_environment

# The host key lives on the home volume, so the clients' known_hosts stays valid across restarts.
mkdir -p "$HOME/.ssh/sshd"
chmod 700 "$HOME/.ssh" "$HOME/.ssh/sshd"
[ -s "$HOME/.ssh/sshd/host_ed25519" ] ||
    ssh-keygen -q -t ed25519 -N '' -C workspace -f "$HOME/.ssh/sshd/host_ed25519"

umask 022
# In the background: the first start clones repositories, and SSH must not wait for that.
[ "${WORKSPACE_BOOTSTRAP:-false}" = true ] && bash "$conf_dir/bootstrap.sh" &

log "starting sshd"
exec /usr/sbin/sshd -D -e -f "$conf_dir/sshd_config"
