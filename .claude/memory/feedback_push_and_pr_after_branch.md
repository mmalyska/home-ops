---
name: feedback_push_and_pr_after_branch
description: Pushing your own work branch is allowed (owner decision 2026-12-17); opening a PR still needs an instruction or a task that says so (D4, 2026-11-01)
metadata:
  node_type: memory
  type: feedback
  originSessionId: 871abdb7-e3e8-4f25-9f33-631b5c8c9860
---

Commit on the feature branch, and push **your own work branch** (`git push [-u] origin <type>/<slug>`) whenever it helps:
at least at each milestone, so the work and the branch's state file survive a lost session. Never push `main`, never
force. Run `gh pr create` only when the user says so, or when the assigned task says to deliver a PR. When the work is
pushed and no PR is asked for, report the state and ask.

**Why:** on 2026-11-01 the owner decided (D4 in the hybrid workflow plan) that there is no standing authorization for
DELIVERY, because a PR, its checks and its merge are the user's call and a merge may deploy. On 2026-12-17 the owner
narrowed that: a session can end at any time (a usage limit, a pod restart, a move to another machine) and the next
agent continues from git, so pushing one's own work branch is allowed without asking. PRs and merges stay with the
user. The rule lives in `AGENTS.md` ("Permissions and Consent") and `.agents/policy/permissions.md`.

**How to apply:** after a milestone, commit and push the branch in the allowed form. Open a PR on an instruction such
as "open the PR". Never merge without fresh consent.
