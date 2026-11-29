# Tasks

## T1 - Replace spec-author with run-plan

Files: `cluster/apps/ai/hermes-agent/skills/run-plan/SKILL.md` (new), `skills/spec-author/` (removed), `values.yaml`
(`profileSkills.default`), `skills/skill-sync/SKILL.md` and `skills/implement-task/SKILL.md` (`related_skills`).
Done: `helm template` renders the skills ConfigMap with `run-plan` and without `spec-author` or its references.

## T2 - Rework implement-task for small cards

Files: `cluster/apps/ai/hermes-agent/skills/implement-task/SKILL.md`, `files/soul-worker.md`.
Done: the skill says standard checks only, NOT RUN for tool limits, checkpoint pushes, the four block reasons and the
`TOO LARGE` split proposal.

## T3 - Orchestrator soul and docs

Files: `files/soul-default.md`, `cluster/apps/ai/hermes-agent/README.md`, `.plans/README.md`, `.agents/bin/check-plans`
(comment only), `files/scripts/kanban-wake-trim.sh` (comment only).
Done: no file outside `.archive/` names `spec-author` except as history; README "Feature work" describes the new
split; `task lint:all` and `.agents/bin/check-plans` pass.

## T4 - Human: reset the live skills right before the merge

Run just before merging (owner runs this or approves it in the session). Order matters: the pod start after the merge locks
`github` and `sdlc-review`, so their edited copies must be restored first, and the old `spec-author` copy must be gone so
nothing seeds or loads it. The merge itself restarts the pod (changed ConfigMaps), so no separate restart is needed.

```sh consent-gated
kubectl -n hermes-agent exec deploy/hermes-agent -c hermes-agent -- sh -c \
  'cd /tmp && export HOME=/opt/data HERMES_HOME=/opt/data &&
   for s in github sdlc-review; do /opt/hermes/.venv/bin/python -m hermes_cli.main skills reset "$s" --restore --yes; done'
kubectl -n hermes-agent exec deploy/hermes-agent -c hermes-agent -- rm -rf /opt/data/skills/spec-author /opt/data/.skill-seed/skills/spec-author
```

Confirm after the restart:

- `github` and `sdlc-review` in `default` match the image (`diff` against `/opt/hermes/skills/...`), and
  `references/renovate-verification.md` is gone;
- the `skills-seeder` log shows `seeded: /opt/data/skills/run-plan/SKILL.md`, and `/opt/data/skills/spec-author` is gone;
- the `skill-lock-seeder` log shows a `locked` line for every skill in `hermes.lockedSkills`;
- `hermes curator status` (per profile) lists the locked skills.
