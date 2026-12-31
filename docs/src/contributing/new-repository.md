# New repository requirements

Every non-archived repository under `mmalyska` must meet these requirements. The platform depends on them: `rudi-the-brain` approves, and `renovate-merge` merges, only Renovate PRs, only where the rules below make an owner approval a GitHub rule, and it reads them with gate G5 of the
[Renovate policy](https://github.com/mmalyska/agent-platform/blob/main/agent-rules/renovate-policy.md). Set them up when the repository is created.
Section 7 is for the coding agents that work in the repository (Claude Code, Codex): it lets a fresh agent pick up unfinished work.

## 1. CODEOWNERS

Create `.github/CODEOWNERS` with this block:

```text
# The last matching line wins. rudi-the-brain and the owner may approve everything, except the paths below.
* @rudi-the-brain @mmalyska

# The owner's paths: an approval by rudi-the-brain does not count here.
# Workflows, CODEOWNERS itself, the agents' rules.
/.github/ @mmalyska
AGENTS.md @mmalyska
CLAUDE.md @mmalyska
.claude/ @mmalyska
```

The paths below the first line are the owner's: only an approval by `mmalyska` counts there. In `CODEOWNERS` the last matching line wins, so they come after
`*`. A repository with a plan folder adds its `plan.md` and `spec.md` files, for example `/docs/plans/**/plan.md @mmalyska`; `tasks.md` and `handoff.md` stay
with the agents. A repository that changes every other one, such as github-workflows, has `* @mmalyska` alone.

Each owner's path must also be on the denylist of the [Renovate policy](https://github.com/mmalyska/agent-platform/blob/main/agent-rules/renovate-policy.md):
rudi approves as `rudi-the-brain`, and that approval does not count there. Change the policy first, then the repository's `CODEOWNERS`.

`agent-rosie` is not a code owner, so an approval from that account does not satisfy code-owner review.

To check the file on a branch: `gh api "repos/mmalyska/<repo>/codeowners/errors?ref=<branch>"` answers with an empty `errors` list.

## 2. Settings and default-branch ruleset

The defaults are two files in [`.github/repository-defaults`](https://github.com/mmalyska/home-ops/tree/main/.github/repository-defaults). Applying them is the owner's step: it needs the **Administration** permission, which the
agents' tokens do not have on purpose, because it also allows removing the protection.

### Settings

`settings.json` allows **squash merging only**, deletes a branch after its merge, offers the "Update branch" button, and turns off auto-merge, the wiki and projects. Keep rebase merging off: GitHub cannot sign the commits it
creates in a rebase, so they arrive unsigned on the default branch even when the PR's commits were signed. The squash commit is signed by GitHub.

On the website, set the same under **Settings → General**. With `gh`:

```sh
gh api --method PATCH repos/mmalyska/<repo> --input .github/repository-defaults/settings.json
```

### Ruleset

`ruleset.json` targets the default branch (`~DEFAULT_BRANCH`) with these rules:

- a pull request is required, with 1 approval, and squash is the only merge method
- code-owner review is required
- approval of the most recent push is required
- stale approvals are dismissed when new commits are pushed
- commits must be signed
- force pushes and branch deletion are blocked
- the only bypass actor is the repository admin role (the Renovate app is not a bypass actor)

On the website, use **Settings → Rules → Rulesets → New ruleset → Import a ruleset**. With `gh`:

```sh
gh api --method POST repos/mmalyska/<repo>/rulesets --input .github/repository-defaults/ruleset.json
```

If the repository has CI checks, add them to the ruleset as required status checks; the file has none, because their names differ per repository. A required check must run on every PR: a workflow that a `paths` filter skips never
reports, and the PR waits for it forever.

If a ruleset already exists, extend it instead of adding a conflicting second one. Set squash-only merging before requiring signed commits, and remove an old classic rule under **Settings → Branches** once the ruleset covers it:
GitHub applies both.

To check the result: `gh api repos/mmalyska/<repo>/rules/branches/<default branch>`.

## 3. Labels

Create the three triage labels:

| Label           | Color    | Meaning                          |
| --------------- | -------- | -------------------------------- |
| `triage/needed` | `fbca04` | Not checked, or the diff changed |
| `triage/clean`  | `0e8a16` | Passed every gate                |
| `triage/owner`  | `d93f0b` | Waiting for the owner            |

For example: `gh label create triage/needed --repo mmalyska/<repo> --color fbca04`.

## 4. Label workflow

Add `.github/workflows/triage-label.yaml`. It calls the reusable workflow, which sets `triage/needed` on every push to a PR:

```yaml
name: "PR Triage Label"

on:
  pull_request:
    types: [synchronize]

permissions:
  contents: read

jobs:
  triage:
    name: Triage label
    uses: mmalyska/github-workflows/.github/workflows/pr-triage-label.yaml@main
    permissions:
      pull-requests: write
```

## 5. Renovate, not Dependabot

Dependency updates come from Renovate, run by the Renovate app (`app/bendo-bot`). The platform reviews only PRs opened by that app, so a Dependabot PR is never reviewed or merged.

- Add `.github/renovate.json5` extending `github>mmalyska/renovate-config`, with `timezone`, `gitAuthor` and `reviewers` as in `homelab-portal`.
- Add `.github/workflows/scheduled-renovate.yaml`, the hourly caller of `mmalyska/github-workflows/.github/workflows/run-renovate.yaml@main`, with the repository secrets `BOT_APP_CLIENT_ID` (the app's Client ID, not its App ID) and
  `BOT_APP_PRIVATE_KEY`, and install the Renovate app on the repository.
- Do not add `.github/dependabot.yml`, and turn off Dependabot security updates in the repository settings: Renovate reads the same vulnerability alerts.

## 6. Secrets the cluster reads

The cluster has one External Secrets store, `bitwarden`, and it reads only the `cluster` Bitwarden project. A secret in any other project answers 404 to External Secrets, even when `bws` in the
devcontainer can read it. Create every secret that a cluster app uses in the `cluster` project.

A private key stored in Bitwarden must end with a newline. Without it, `ssh-keygen` and `ssh-add` fail with "error in libcrypto".

## 7. Agent instructions and work state

Agents work on a repository in sessions that can end at any time: a usage limit, a pod restart, or the owner moving
from the cluster to a laptop. A fresh agent continues from files in git, never from the old chat. For that:

- Put the instructions in `AGENTS.md` at the root, the file both Claude Code and Codex read. Do not add a `CLAUDE.md`
  beside it: Claude Code then stops reading `AGENTS.md` by default. A repository without instructions of its own
  gets only the global ones.
- Say in `AGENTS.md` **where a branch's state file lives**, in one line an agent can follow from the branch name. For
  example: "the state of branch `<type>/<slug>` is in `.plans/<slug>/`" (the home-ops plan layout, `plan.md` and
  `tasks.md`), or "the state is in `docs/handoff.md`" in a repository that has one piece of work at a time. A fresh agent reads this line to find the state file of the branch it continues;
  there is no other pointer.
- The state file says where the work stands, what was decided, what waits for the owner and the exact next step. The
  agent updates it at each milestone, **commits it and pushes the branch**: an unpushed file is lost with the pod's
  volume and never reaches another machine.
- A PR that leaves work for later carries the updated state file, so the state shows in the PR diff.

## What the platform does when something is missing

A repository gets Renovate reviews and merges only when it has a `renovate` line other than `off` in `agent-rules/repositories.yaml` of `mmalyska/agent-platform` (an owner's path), and the Hub GitHub App is installed on it.

- **Gate G5.** The gate reads `rules/branches/<default branch>`, which needs no admin access. A repository that lacks the ruleset is treated as denylisted: no PR there is approved or merged, and the review says so.
- **No CI checks.** A repository with no CI checks never merges, because there is nothing for gate G3 to confirm.
- **Dependabot PRs.** The platform never sees them. Merge them yourself, or move the repository to Renovate.
