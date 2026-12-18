---
name: feedback_push_and_pr_after_branch
description: Pushing your own work branch is allowed (owner decision 2026-12-17); opening a PR needs no question within a plan the owner approved (2026-12-18), otherwise an instruction (D4, 2026-11-01)
metadata:
  node_type: memory
  type: feedback
  originSessionId: 871abdb7-e3e8-4f25-9f33-631b5c8c9860
---

Commit on the feature branch, and push **your own work branch** (`git push [-u] origin <type>/<slug>`) whenever it helps:
at least at each milestone, so the work and the branch's state file survive a lost session. Never push `main`, never
force. Open a PR without asking for work in a plan the owner approved: its tasks, and the fixes they turn out to need. For
other work run `gh pr create` only when the user says so; when it is pushed and no PR is asked for, report the state and ask.

**Why:** on 2026-11-01 the owner decided (D4 in the hybrid workflow plan) that there is no standing authorization for
DELIVERY, because a PR, its checks and its merge are the user's call and a merge may deploy. On 2026-12-17 the owner
narrowed that: a session can end at any time (a usage limit, a pod restart, a move to another machine) and the next
agent continues from git, so pushing one's own work branch is allowed without asking. On 2026-12-18, after a day of waiting on
"shall I open the PR?", the owner allowed PRs within an approved plan too. Merges stay with the user. The rule lives in `AGENTS.md` ("Permissions and Consent") and `.agents/policy/permissions.md`.

**How to apply:** after a milestone, commit and push the branch in the allowed form. In an approved plan, open the PR
when its checks pass; otherwise on an instruction such as "open the PR". Never merge without fresh consent.
