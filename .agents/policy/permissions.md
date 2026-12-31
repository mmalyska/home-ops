# Permission Matrix

Detailed policy behind the classes and consent protocol in [`AGENTS.md`](../../AGENTS.md). This file owns the per-tool command lists, the read-only `exec` allowlist and the merge-impact map.

Nothing in this file authorizes a mutation. Every command under GITOPS_TRIGGER, RUNTIME_MUTATION and DESTRUCTIVE needs fresh consent from the user in the current session, naming the action, the target and the effect.

**Unlisted rule:** an operation that is not listed takes the stricter class. A command whose effect cannot be told from its text (for example `gh api` with the method set late in the command) is treated as consent-required.

**Format:** a backticked span that starts with `Bash` and a parenthesis is a Claude Code permission pattern and must match `.claude/settings.json` exactly (no test checks this since the instruction tests were removed in #6073: keep both in step by hand, in both directions, with the class here matching the list `allow`, `ask` or `deny` there). Text outside such spans is policy for every harness.

## READ

Reads that expose no secret value. Allowed.

Claude patterns (`allow`):

- Kubernetes: `Bash(kubectl get *)`, `Bash(kubectl describe *)`, `Bash(kubectl logs *)`, `Bash(kubectl top *)`, `Bash(kubectl diff *)`, `Bash(kubectl config current-context*)`, `Bash(kubectl config get-contexts*)`, `Bash(kubectl config get-clusters*)`, `Bash(kubectl config get-users*)`, `Bash(kubectl config view)`, `Bash(kubectl config view *)`, `Bash(kubectl version*)`, `Bash(kubectl rollout status *)`, `Bash(kubectl rollout history *)`, `Bash(kubectl auth can-i *)`
- Talos: `Bash(talosctl get *)`, `Bash(talosctl health*)`, `Bash(talosctl logs *)`, `Bash(talosctl version*)`, `Bash(talosctl dmesg*)`, `Bash(talosctl ps*)`, `Bash(talosctl services*)`, `Bash(talosctl disks*)`, `Bash(talosctl memory*)`, `Bash(talosctl cpu*)`
- Terraform: `Bash(terraform show*)`, `Bash(terraform state list*)`, `Bash(terraform state show*)`
- ArgoCD: `Bash(argocd app list*)`, `Bash(argocd app get *)`, `Bash(argocd app diff *)`, `Bash(argocd proj list*)`
- Helm: `Bash(helm list*)`, `Bash(helm status *)`, `Bash(helm get *)`, `Bash(helm show *)`, `Bash(helm repo list*)`, `Bash(helm search *)`
- Task: `Bash(task --list*)`
- Git: `Bash(git status*)`, `Bash(git log *)`, `Bash(git diff *)`, `Bash(git branch)`, `Bash(git branch --list)`, `Bash(git branch --show-current)`, `Bash(git branch -a)`, `Bash(git branch -r)`, `Bash(git branch -v)`, `Bash(git branch -vv)`, `Bash(git branch -av)`, `Bash(git branch -avv)`, `Bash(git branch --all)`, `Bash(git branch --remotes)`
- GitHub: `Bash(gh pr view*)`, `Bash(gh pr list*)`, `Bash(gh pr diff*)`, `Bash(gh pr checks*)`, `Bash(gh pr status*)`, `Bash(gh run view*)`, `Bash(gh run list*)`, `Bash(gh run watch*)`, `Bash(gh label list*)`, `Bash(gh api --method GET *)`, `Bash(gh api -X GET *)`

Policy (all harnesses):

- `argocd app get/list/diff`, `talosctl get`, `kubectl get/describe/logs` are allowed; `kubectl get secret` and the other secret reads are SECRET_ACCESS.
- `kubectl port-forward` and `kubectl exec` of an allowlisted command (below) are READ. Claude prompts for every `exec` and for `port-forward`, which is stricter than this policy.
- `ceph`, CNPG plugin (`status`, `psql` read queries) and `bws secret list` are READ when they print no secret value.
- `gh api` is READ only with an explicit GET method and no field or input flags. The allow patterns are prefix matches, so a later flag in the same command can change the method; the `ask` patterns under GITOPS_TRIGGER cover the known cases and every other form falls back to a prompt.
- Allow patterns carry no trailing wildcard where extra options could change the meaning: `git branch` is allowed only in the exact listed forms (so `git branch -a -D <name>` is not allowed), and `kubectl config` only for its read subcommands. A forced refresh (`argocd app get|diff` with `--refresh` or `--hard-refresh`) is RUNTIME_MUTATION and is asked about even though `argocd app get *` is allowed, because `ask` outranks `allow`. Changing the kubectl context or kubeconfig, and changing the local Helm repositories, also need consent.
- `helm get values` can print secret values: it is SECRET_ACCESS even though `helm get *` is allowed. The `deny` rule wins.

### Read-only `exec` allowlist

`kubectl exec` is RUNTIME_MUTATION unless the exact command is on this list: `ceph status`, `ceph health detail`, `ceph df`, `ceph osd perf`, `ceph osd tree`, `ceph config get`. Run it in the `rook-ceph-tools` deployment. Any other command, any pipe or shell wrapper, any added argument not listed here is RUNTIME_MUTATION.

## LOCAL_CHECK

Render, lint, test, diff, plan. Allowed. Treat `plan` and `helm template` output as sensitive: do not paste Secret manifests into plans, PRs or logs.

Claude patterns (`allow`): `Bash(terraform plan*)`, `Bash(helm template *)`, `Bash(task lint:*)`, `Bash(helm lint *)`, `Bash(yamllint *)`

Policy: `kubectl kustomize`, `terraform fmt/validate`, `prettier --check`, `shellcheck`, `pre-commit run`, `git diff --check`.

## REPO_WRITE

Edits in the working tree. Allowed in a linked worktree only. No Claude patterns: file edits are governed by the worktree rule in `AGENTS.md`.

## DELIVERY

`git commit` on a feature branch is allowed for implementation tasks. `git push` of the agent's **own work branch** (the
`feat/`, `fix/`, `chore/` or `docs/` branch it works on) is allowed without asking, so its work and its state file
survive a lost session (owner decision 2026-12-17). Never `main`, never a force push.

`gh pr create` is allowed without asking for work in **a plan the owner approved**: its tasks, and the fixes they turn out
to need (owner decision 2026-12-18). The PR states its impact and its checks, as always. For any other work, and for PR
comments, an explicit instruction is needed. Opening a PR never includes merging it or enabling auto-merge
(GITOPS_TRIGGER).

A subagent may do the same for a task of a plan the owner approved, when the conductor assigns it that delivery (owner
decision 2026-12-19; `AGENTS.md`, "Agent topology", Limits).

Claude patterns:

- `allow`: `Bash(git add *)`, `Bash(git commit *)`, `Bash(git push -u origin feat/*)`, `Bash(git push -u origin fix/*)`,
  `Bash(git push -u origin chore/*)`, `Bash(git push -u origin docs/*)`, `Bash(git push origin feat/*)`,
  `Bash(git push origin fix/*)`, `Bash(git push origin chore/*)`, `Bash(git push origin docs/*)`, `Bash(gh pr create*)`
- `ask`: `Bash(git push*--force*)`, `Bash(git push* -f*)`, `Bash(git push*+*)`
- `deny`: `Bash(git commit*--no-verify*)`, `Bash(git commit -n*)`, `Bash(git commit* -n)`, `Bash(git commit* -n *)`, `Bash(git push*--no-verify*)`, `Bash(git push*origin main*)`, `Bash(git push*:main*)`

Policy: push in the form `git push [-u] origin <type>/<slug>`, which the allow patterns match; a bare `git push` or
another form still asks. `ask` outranks `allow`, so `--force`, `-f`, `--force-with-lease` and a `+` refspec anywhere in
the command ask, and a refspec to `main` is denied. Never push to `main`, never skip hooks (`--no-verify`, and
`git commit -n`, which is the same thing). The `-n` patterns also match a message that contains `-n`; rewrite the
message. Residual: `-n` bundled behind another short flag (for example `-an`) is not matched by any pattern, so it
relies on this instruction and on review, never force-push without consent. PR comments are DELIVERY and need an
instruction.

## SECRET_ACCESS

Reading secret values. Denied. Use references and schemas; never write values to tracked files, plans, logs or prompts.

Claude patterns (`deny`): `Bash(kubectl get secret*)`, `Bash(kubectl describe secret*)`, `Bash(kubectl get serviceaccount*)`, `Bash(kubectl config view*--raw*)`, `Bash(talosctl get secret*)`, `Bash(sops -d *)`, `Bash(sops --decrypt *)`, `Bash(helm get values*)`, `Bash(bws secret get*)`, `Bash(printenv*)`, `Bash(env)`

Policy: also `talosctl kubeconfig`/`talosconfig` output, `kubectl exec ... env`, `cat` of `.envrc` or token files, `bws secret get` through any wrapper.

## GITOPS_TRIGGER

Anything whose effect is a deploy through Git or CI. Fresh consent per action with an impact statement from the merge-impact map.

Claude patterns (`ask`): `Bash(gh pr merge*)`, `Bash(gh api *POST*)`, `Bash(gh api *PUT*)`, `Bash(gh api *PATCH*)`, `Bash(gh api *DELETE*)`, `Bash(gh api graphql*)`, `Bash(gh api * -f *)`, `Bash(gh api * -F *)`, `Bash(gh api * --field *)`, `Bash(gh api * --raw-field *)`, `Bash(gh api * --input *)`

Policy: merging a PR by any route (UI, `gh pr merge`, `--auto`, the API), enabling auto-merge, editing Renovate automerge rules, changing `syncPolicy` or `enabled` in `app-config.yaml`. **A merge may deploy.** Renovate PRs that automerge are an owner-configured path outside agent authority. The standing exceptions are defined in [`AGENTS.md`](../../AGENTS.md): Renovate merges by the platform (rudi approves under `agent-rules/renovate-policy.md`, `renovate-merge` merges with `merge-pr`) and merges by the orchestrator. The Hermes `default` profile has none while `merge_enabled` in [`hermes-merge-policy.md`](hermes-merge-policy.md) is `false`.

The impact statement names: which paths change, which Applications will sync (prune on or off), whether HCP Terraform will apply, whether a tuppr upgrade resource changes, and the rollback (revert PR plus any live step).

### Merge-impact map

| Path changed                                                                                         | Effect of merging to `main`                                                          |
| ---------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------ |
| `cluster/apps/**`, `cluster/appsets/**`, `cluster/projects/**`, `cluster/bootstrap-application.yaml` | ArgoCD auto-sync (`selfHeal`); prune per app                                         |
| `cluster/apps/system/tuppr/**`                                                                       | Node and Kubernetes upgrades                                                         |
| `provision/terraform/cloudflare/**`                                                                  | HCP Terraform run; applied only after it is confirmed (consent)                      |
| `charts/**`                                                                                          | Through the apps that depend on them; bump `Chart.yaml` version for `file://` charts |
| `.github/renovate*`                                                                                  | Renovate automerge policy                                                            |
| `.github/workflows/**`, `docs/**`                                                                    | CI behaviour and public docs publication                                             |
| `provision/talos/**`                                                                                 | None automatically (manual `task talos:apply`)                                       |
| `AGENTS.md`, `.agents/**`, `.claude/**`, `.plans/**`                                                 | None                                                                                 |

## RUNTIME_MUTATION

Changes to live state. Fresh consent per action naming target and effect.

Claude patterns (`ask`):

- GitHub: `Bash(gh workflow run*)`, `Bash(gh run rerun*)`
- Kubernetes: `Bash(kubectl apply*)`, `Bash(kubectl create*)`, `Bash(kubectl delete*)`, `Bash(kubectl patch*)`, `Bash(kubectl replace*)`, `Bash(kubectl edit*)`, `Bash(kubectl set *)`, `Bash(kubectl annotate*)`, `Bash(kubectl label*)`, `Bash(kubectl taint*)`, `Bash(kubectl scale*)`, `Bash(kubectl exec*)`, `Bash(kubectl cp *)`, `Bash(kubectl drain*)`, `Bash(kubectl cordon*)`, `Bash(kubectl uncordon*)`, `Bash(kubectl rollout restart*)`, `Bash(kubectl rollout undo*)`, `Bash(kubectl rollout pause*)`, `Bash(kubectl rollout resume*)`, `Bash(kubectl config set*)`, `Bash(kubectl config use*)`, `Bash(kubectl config delete-*)`, `Bash(kubectl config rename-context*)`, `Bash(kubectl config unset*)`
- ArgoCD: `Bash(argocd app sync*)`, `Bash(argocd app terminate-op*)`, `Bash(argocd app set*)`, `Bash(argocd app patch*)`, `Bash(argocd app create*)`, `Bash(argocd app delete*)`, `Bash(argocd app rollback*)`, `Bash(argocd app get *--refresh*)`, `Bash(argocd app get *--hard-refresh*)`, `Bash(argocd app diff *--refresh*)`, `Bash(argocd app diff *--hard-refresh*)`
- Helm local configuration: `Bash(helm repo add*)`, `Bash(helm repo remove*)`, `Bash(helm repo update*)`, `Bash(helm repo index*)`
- Talos: `Bash(talosctl apply-config*)`, `Bash(talosctl upgrade*)`, `Bash(talosctl patch*)`, `Bash(talosctl edit*)`, `Bash(talosctl bootstrap*)`, `Bash(talosctl reboot*)`, `Bash(talosctl shutdown*)`
- Terraform: `Bash(terraform apply*)`, `Bash(terraform import*)`, `Bash(terraform state mv*)`, `Bash(terraform state rm*)`, `Bash(terraform taint*)`, `Bash(terraform refresh*)`
- Bitwarden: `Bash(bws secret create*)`, `Bash(bws secret edit*)`, `Bash(bws secret delete*)`
- Task wrappers: `Bash(task talos:apply*)`, `Bash(task talos:upgrade*)`, `Bash(task argocd:sync*)`, `Bash(task terraform:apply*)`, `Bash(task bootstrap:*)`

Policy (no Claude pattern, covered by the unlisted rule): `argocd app` forced refresh, `ceph tell ... config set`, `ceph osd out`, CNPG `backup`, `promote`, `restart`, `hibernate`, `helm install/upgrade/uninstall/rollback`, `kubectl exec` of anything not on the allowlist.

## DESTRUCTIVE

Data or identity loss. Use the deepest review level, record backup and rollback evidence, and obtain consent immediately before each action.

Claude patterns:

- `ask`: `Bash(talosctl reset*)`
- `deny`: `Bash(terraform destroy*)`, `Bash(argocd app sync*--prune*)`, `Bash(argocd app sync*--replace*)`, `Bash(argocd app sync*--force*)`

Policy: PVC, namespace or CRD deletion; Ceph OSD, pool or mon removal (`ceph osd purge`); CNPG cluster or backup deletion; S3 backup bucket changes; key or credential rotation; node reset. `terraform destroy` stays denied. An Argo CD sync with `--prune`, `--replace` or `--force` deletes or recreates live objects (a prune of an app that ships CRDs deletes every resource of those kinds): it is the owner's action, and Claude denies it. The dev-workspace token is allowed to sync, so this rule, not the token, is the limit (`docs/src/k8s/dev-workspace.md`). `kubectl delete` is RUNTIME_MUTATION in general and DESTRUCTIVE for the objects above.

## Enforcement per harness

| Harness     | Enforcement                                                                                                  |
| ----------- | ------------------------------------------------------------------------------------------------------------ |
| Claude Code | `.claude/settings.json` mirrors this file; the `git-workflows` plugin hook is a backstop, not a dependency   |
| Codex       | Instruction only until the PR-2 spike; any execution-policy rules would live in the user-level configuration |
| OpenCode    | Manual contract: read `AGENTS.md` and this file; no parity claim                                             |
| All         | pre-commit (gitleaks, attribution), CI, review. A model can disobey an instruction; these are the backstop   |
