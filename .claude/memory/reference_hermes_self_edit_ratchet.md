---
name: reference_hermes_self_edit_ratchet
description: Hermes' self-improvement only ever tightened its process skills and caused block loops; run-plan and implement-task are now locked (hermes curator lock)
metadata:
  type: reference
---

Found 2026-11-28 while diagnosing why Hermes feature work never finished (plan `hermes-coordination-rework`):

- The background "Self-improvement review" patched `spec-author` dozens of times in two weeks. Every patch raised the evidence
  bar (about 3.5K characters plus a 7K `references/renovate-preset-verification.md` not in git), and the orchestrator copied
  those rules into every card. The cards grew to 12.4K characters and the worker blocked in a loop.
- A skill the seeder finds edited is kept ("kept local edits"), so git changes to it do not deploy until the live copy is
  removed by hand. A skill dropped from `profileSkills` also stays on the volume and stays loaded.
- Fix: `hermes.lockedSkills` + init container `skill-lock-seeder` run `hermes curator lock` (stored in the profile's
  `skills/.usage.json`). Locked skills change only through git.
- `kanban_show` has no options and returns every comment (seen up to 103K characters); the only way to keep the orchestrator's
  context small is small cards and short comments.

**How to apply:** when a Hermes process skill misbehaves, diff the live copy in the pod with git before editing git. Do not
unlock `run-plan` or `implement-task` to let Hermes "learn"; take its suggested change from the review summary into git.
Related: [[reference_hermes_64k_context_floor]].
