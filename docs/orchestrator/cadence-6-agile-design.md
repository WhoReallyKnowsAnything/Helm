# Helm on Cadence 6: agile path only

Design note for the move from the Cadence phase path to the agile path. Checked against the Cadence 6.0.2 source and against
a throwaway 6.0.2 project. "Source" names files under the 6.0.2 plugin root.

## What changed in Cadence

| Touch point | 5.1.2 | 6.0.2 | Helm | Source |
|---|---|---|---|---|
| cad-context, -plan, -execute, -verify, -milestone, -audit, -health, -map, -coverage, -phase, -progress | present | gone | remove | `skills/` |
| cad-next, -release, -backlog, -land, -task, -capture, -debug, -spike, -why, -docs-verify, -plan-review, -minimalism-review, -decision-review, -agile, -config | present | present | dispatch | `skills/*/SKILL.md` (`argument-hint`) |
| `planning.mjs status`, `audit`, `uat status`, `criteria-coverage`, `capture-sections` | present | gone | remove | `cadence-core/bin/planning.mjs` |
| `agile.mjs step --dir` | present | present | keep | `cadence-core/bin/agile.mjs` |
| `planning.mjs trace render` | present | present, only `counts` and `outcomes` | keep the counts, drop the role rows | `cadence-core/bin/lib/trace.mjs` |
| `workflow.skip_discuss`, `workflow.verifier`, `planning.code_map`, `review.triggers.risk_surface.gate`, `review.triggers.phase_diff.gate`, `roles.cad-assumptions-analyzer.*` | present | unknown key, fails the whole `get` | remove | `cadence-core/config.schema.json` |
| `roles.<role>.model` | text | text or null (session model) | read null | `cadence-core/config.schema.json` |
| Settings file | `.planning/config.json` | `~/.claude/cadence/config.json`, one `projects` section per project | read through `config.mjs get` | `cadence-core/bin/lib/config-convert.mjs`, `project-section.mjs` |
| Open release | `git.release_branch_name` | `cadence.releaseBranch` in local git config, old key still read | read git config, then the key | `cadence-core/bin/lib/agile-git.mjs` |
| `cadence.publishForVerification` | read | not read | remove the warning | no match in `cadence-core/bin` |

## Decisions

1. **Helm never converts a project.** In 6.0.1+ a plain read (`config.mjs get`, `agile.mjs step`) moves the project's settings and
   deletes `.planning/config.json`. The board reads on every selection. Helm sets `CADENCE_CONVERT=off` on every Cadence
   script it runs, so only a command the user starts converts a project.
2. **One board.** It shows the release, the sprint and the next step. A project that is not on the agile path gets one line that says
   to run cad-agile, and the cad-agile button.
3. **Settings location.** Helm asks `config.mjs get`, which merges the global file, the project section and an old file. Helm does not
   merge JSON itself. The board also refreshes when `~/.claude/cadence/config.json` changes.
4. **cad-next, cad-release and cad-land run in the orchestrator session, in the main checkout.** They run
   `git switch <release branch>` (`references/release-branch.md`, `workflows/build.md`, `workflows/release.md`). Git refuses that in a
   worker's worktree while the main checkout has the branch, and the board reads the main checkout. This is the rule cad-land has
   today. The cost: the orchestrator is busy during a sprint build.
5. **The phase leaves the dispatch line.** So do the override reason and the gates G1, G2, G3 and G4: the commands they guarded are gone.
6. **The typed-command gate is removed.** It gated only cad-plan, cad-execute and cad-milestone. `install.sh` removes its two hook entries.
7. **The run record keeps its tab** without role rows and without the phase picker, because 6.0.2 records neither.

## Dispatch line

`Cadence stage: skill=<skill>[ arg=<text>] model=<model|none> effort=<effort|none>`

| Skill | `arg` | Runs in |
|---|---|---|
| cad-next, cad-release, cad-land | none | orchestrator session, main checkout |
| cad-docs-verify | none | worker |
| cad-task, cad-debug, cad-capture, cad-spike | required text | worker |
| cad-backlog, /seldon:seldon | optional text | worker |
| cad-why, cad-plan-review, cad-minimalism-review, cad-decision-review | required path inside the project (cad-why also takes `:<line>`) | worker |
| cad-config | `key=value` pairs from the recommended table | worker |
| cad-agile | optional `--brief .planning/seldon[/<slug>]` | worker |

- Text: 1 to 2000 characters, no control character or newline, no token that starts with `--`.
- Path: `[A-Za-z0-9._/-]+`, relative, no `..` part, no leading `-`.
- Label: the text after `/cadence:` (`cad-task`), and `seldon` for Seldon.

## Board controls

- **Next: <step>** sends cad-next. It is off when nothing waits or when the step cannot be read.
- **Menu:** cad-release (only with an open release), cad-land, cad-docs-verify.
- **cad-agile** with an optional brief.
- **One skill picker and one text field** for the skills that take text or a path.
- **Seldon** field and one hand-off button per design folder.
- **Config check:** `workflow.plan_check=true`, `review.triggers.plan.gate=advisory`, `review.triggers.diff.gate=off`.

## Stage sessions settings

Two rows: `agile` (cad-agile) and `utility` (every other worker). The five phase rows go. cad-next has no row, because it runs in
the orchestrator session.

## Removed screens

Context, Plan (review and plan notes), Execute, Verify (UAT, its merge gate and override) and Milestone, with the phase picker, the
phase rows, the health strip and the per-phase worker overlay. Sprint screens are a later task.
