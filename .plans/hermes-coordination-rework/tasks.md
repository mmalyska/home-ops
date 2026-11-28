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

## T4 - Human: reset the live skill after merge

After the PR merges and Argo CD syncs, remove the live copies so the seeder writes git's skills (owner runs this or
approves it in the session):

```sh consent-gated
kubectl -n hermes-agent exec deploy/hermes-agent -c hermes-agent -- rm -rf /opt/data/skills/spec-author /opt/data/.skill-seed/skills/spec-author
kubectl -n hermes-agent rollout restart deploy/hermes-agent
```

Confirm: the `skills-seeder` log shows `seeded: /opt/data/skills/run-plan/SKILL.md`, and `/opt/data/skills/spec-author` is
gone.
