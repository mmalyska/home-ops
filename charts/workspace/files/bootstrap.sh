#!/usr/bin/env bash
# Applies the dotfiles once per home volume. REMOTE_WORKSPACE=1 tells them that they run in a remote workspace: they set up
# commit signing and clone the repository list to /workspaces. GITHUB_TOKEN comes from the environment. A failure is logged
# and does not stop the workspace. To run it again, delete ~/.local/share/chezmoi and restart the pod.
set -u

log() { echo "bootstrap: $*"; }

if [ -d "$HOME/.local/share/chezmoi/.git" ]; then
    log "dotfiles already applied; run 'chezmoi update' to pull changes"
    exit 0
fi
log "applying mmalyska/dotfiles (first start of this home volume)"
timeout 900 chezmoi init --apply --promptDefaults mmalyska/dotfiles </dev/null ||
    log "dotfiles failed; run: chezmoi init --apply --promptDefaults mmalyska/dotfiles"
