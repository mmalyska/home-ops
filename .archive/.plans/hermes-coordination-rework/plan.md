---
status: shipped
owner: repository owner
profile: STANDARD
topology: SOLO
base_sha: e2d2aa0466d88fb6b769f96e6dd4a1b375d8390a
branch: feat/hermes-coordination-rework
worktree: .worktrees/feat/hermes-coordination-rework
pr: "#6503"
started: 2026-11-28
updated: 2026-11-29
---

# Hermes coordination rework

## Goal

Make the Hermes `default` (orchestrator) and `worker` profiles finish feature work instead of looping on blocked cards, by
moving design out of Hermes and keeping every card small enough for one worker run.

## Evidence (2026-11-14 to 2026-11-28, Loki and `hermes kanban show`)

- Worker: 229 `kanban_complete`, 27 `kanban_block`. The Renovate check and post-merge cards (narrow, templated) almost always
  complete; narrow implementation cards (docs-build T2, the `pinDigests` fix) finished in one or two runs.
- All 15 `block_loop_detected` events came from four orchestrator-written evidence cards. `docs-build-supply-chain T3`
  (`t_a4d00a11`) took 13 runs and 58 comments; `renovate-v45-schema T1` (`t_7babc619`, then `t_2f1dd8d0`) took 8 runs and
  hit the same wall: Renovate cannot resolve `local>` presets on `--platform=local`.
- Card bodies grew with each correction: 1.4K, 5K, then 12.4K characters. The 12.4K card asks the cheap worker model to
  build a fail-closed offline preset resolver, a provenance manifest and a semantic assertion harness. Its block reasons say
  "execution capability limitation, not access failure".
- `kanban_show` has no options and returns every comment (up to 103K characters). The thread session was compressed
  10 times in one afternoon, and the orchestrator then unblocked a card that was not blocked and completed one that was
  archived.
- Hermes' self-improvement added about 3.5K characters of stricter evidence rules to its live `spec-author` and a 7K
  `references/renovate-preset-verification.md` that is not in git. The rules only ever raise the evidence bar, and while the
  live copy differs, the git version does not deploy.

## Owner decisions (2026-11-28, this session)

1. Design is done by the owner in an interactive session (Claude Code or Codex), ending in a merged plan with small tasks.
   Hermes runs merged plans and small single-PR requests; it writes no spec and no plan.
2. Default verification is the repository's standard checks (its `AGENTS.md` and CI). An extra check only when the task
   names it. A check that cannot run because of a tool limit is NOT RUN with the reason, not a block.
3. Hermes' local `spec-author` edits are dropped; the new git version replaces them.
4. Implementation cards run on `main` (`model` on the card); Renovate cards stay on `main-cheap`.

## Design

- `spec-author` is replaced by `run-plan` (default profile): size check, one card per task, small bodies that link the task
  instead of copying it, `model: main`, block handling that escalates to the owner after the second block and never edits a
  card or adds requirements, a short PR audit, and status from `kanban_list` instead of `kanban_show`.
- `implement-task` (worker): standard checks only, NOT RUN for tool limits, push work-in-progress commits as checkpoints,
  block only for a missing decision, access, scope or a task too large (with a proposed split), no tool building the task
  does not name.
- Souls, README, `.plans/README.md` and related skill metadata follow.
- Managed skills (owner decision 2026-11-29): every skill seeded from git plus the built-in `github` and `sdlc-review` are
  locked (`hermes.lockedSkills`); both souls say the managed skills win over any other skill. The review had moved its
  evidence rules into those two built-in skills (12 and 6 patches, a 9.9K reference), which also stopped their upstream
  updates. Learned skills stay free, and the curator handles the ones the review creates; every skill edit waits for the
  owner's approval (`skills.write_approval: true`, decision 2026-11-29).
- Live step right before the merge (consent-gated, task T4): restore `github` and `sdlc-review` with
  `hermes skills reset --restore`, and remove the live `spec-author` directory.

## Out of scope

- The Renovate daily pipeline skills, `pr-gate-check.py`, `kanban-wake-trim.sh`: they work.
- The in-flight `renovate-v45-schema` cards: the owner decides whether to redesign T1 interactively or drop it.

## Status

Shipped in #6503 (merged 2026-11-29). Live steps done with the owner's consent on 2026-11-29:

- T4 before the merge: `github` and `sdlc-review` in `default` restored from the image, the live `spec-author` removed.
- After the merge: `run-plan` seeded, 14 locks set, `skills.write_approval: true` in both profiles, `spec-author` absent.
- The worker's `github` had also been edited by its review (`references/code-review.md`, 2026-11-27); it was unlocked,
  restored from the image and locked again.
- The blocked `renovate-v45-schema` card `t_2f1dd8d0` was archived (dropped by the owner).

Not yet observed: a staged skill edit under `skills.write_approval`, and a feature run end to end under `run-plan`.
Knowledge kept outside the archive: the Hermes README ("Feature work", "Managed and learned skills") and the memory note
`reference_hermes_self_edit_ratchet`.
