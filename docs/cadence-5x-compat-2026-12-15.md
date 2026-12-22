# Helm against Cadence 5.x (2026-12-15)

Helm was checked against Cadence 5.1.2, the installed version. Two changes broke Helm, and this task fixes both:

1. Cadence 5.1.0 removed `planning.mjs trace suggest`. Helm still called it, so the board showed
   `suggest: usage trace <append|render|ignore>` and the Run record screen showed no figures. Helm's suggest
   feature is removed (the user chose this on 2026-12-15).
2. Cadence 5.0.0 replaced `agile.mjs next` with `agile.mjs step`, which answers `{ok, step, sprint?, warnings}`. Helm still read the
   4.5-4.7 shape `{release, next:{...}}`, so the agile panel failed on every 5.x agile project, and
   `dispatch-task.sh --cycle-open` never saw an open release. Helm now calls `step`, reads `step` and `sprint`, and reads the
   open release from `git.release_branch_name`.

`scripts/cadence-compat-check.mjs` now proves each touch point below after every Cadence update. The list it
reads is `scripts/cadence-touchpoints.txt`. Run it after each update (see README, "After a Cadence update").

## Touch points

Line numbers are for the commit that adds this report. The manifest holds the same list.

### Skills Helm sends

| Skill | Where |
|---|---|
| `cad-context`, `cad-plan`, `cad-execute`, `cad-verify`, `cad-milestone` (board stages) | `Sources/Helm/WorkflowDispatch.swift:11` (`/cadence:cad-<stage>`), `Sources/Helm/WorkflowGates.swift:6` |
| `cad-audit`, `cad-health`, `cad-map`, `cad-docs-verify`, `cad-coverage`, `cad-minimalism-review`, `cad-decision-review`, `cad-config`, `cad-phase`, `cad-agile` (chip table) | `Sources/Helm/WorkflowDispatch.swift:89-93` |
| `cad-spike` | `Sources/Helm/WorkflowDispatch.swift:79` |
| `cad-land` | `Sources/Helm/WorkflowStore.swift:400` |
| `cad-capture` | `Sources/Helm/UATOverride.swift:39` |
| `cad-plan-review` | `Sources/Helm/PlanNoteMessage.swift:24` |
| `cad-task`, `cad-progress` and the stage allowlist | `orchestration/prompts/task-drafting-mode.md:231-311`, `orchestration/prompts/worker-dependency-awareness.md:49` |

The worker label is `cad-<stage>-p<N>` (`Sources/Helm/WorkflowDispatch.swift:71`). It is Helm's own name, so
Cadence cannot break it.

### Agents (config role keys)

`cad-assumptions-analyzer`, `cad-planner`, `cad-plan-checker`, `cad-executor`, `cad-verifier`
(`Sources/Helm/CadenceConfig.swift:10`) and `cad-reviewer` (`Sources/Helm/CadenceConfigCheck.swift:45`).

### Scripts and subcommands

| Call | Where |
|---|---|
| install root from `installed_plugins.json` `cadence@cadence` `installPath` | `Sources/Helm/CadenceLocator.swift:25-36`, `orchestration/lib/dispatch-task.sh:200-217`, `orchestration/lib/typed-command-gate.js:33-34` |
| `planning.mjs status` (`--dir` in the dispatch script) | `Sources/Helm/CadenceStatus.swift:26`, `orchestration/lib/dispatch-task.sh:222`, `orchestration/lib/typed-command-gate.js:115` |
| `planning.mjs audit` | `Sources/Helm/CadenceConfig.swift:65`, `Sources/Helm/MilestoneAudit.swift:84`, `orchestration/lib/typed-command-gate.js:88` |
| `planning.mjs criteria-coverage` | `Sources/Helm/MilestoneAudit.swift:84`, `orchestration/lib/typed-command-gate.js:93` |
| `planning.mjs uat status --phase` | `Sources/Helm/UATStatus.swift:43`, `orchestration/prompts/worker-dependency-awareness.md:211` |
| `planning.mjs plan-overlap --phase` | `Sources/Helm/PlanReviewStore.swift:36`, `Sources/Helm/ExecuteCadence.swift:52` |
| `planning.mjs replay-check --phase` | `Sources/Helm/ExecuteCadence.swift:52` |
| `planning.mjs capture-sections` | `Sources/Helm/CadenceHealth.swift:37` |
| `planning.mjs trace render [--phase]` | `Sources/Helm/RunRecordRender.swift:11` |
| `config.mjs get <keys>` | `Sources/Helm/CadenceConfig.swift:31`, `Sources/Helm/CadenceConfigCheck.swift:51`, `orchestration/lib/typed-command-gate.js:81` |
| `config.mjs get --file .planning/config.json git.release_branch_name` | `Sources/Helm/CadenceAgile.swift:29`, `orchestration/lib/dispatch-task.sh:207` (`--cycle-open`) |
| `agile.mjs step --dir` | `Sources/Helm/CadenceAgile.swift:28` |

Helm calls no `route.mjs`, `risk-check`, `plan-range`, `release *`, `git-guard.mjs` or `git-publish.mjs`.

### Config keys

`workflow.skip_discuss`, `workflow.plan_check`, `workflow.verifier`, `planning.code_map`,
`review.triggers.plan.gate`, `review.triggers.diff.gate`, `review.triggers.risk_surface.gate`,
`review.triggers.phase_diff.gate`, `roles.<agent>.model`, `roles.<agent>.effort`, `git.release_branch_name`
(`Sources/Helm/CadenceConfig.swift:18-19`, `Sources/Helm/CadenceConfigCheck.swift:32-45`,
`Sources/Helm/PlanReviewActions.swift:6`, `Sources/Helm/WorkflowStore.swift:555`). Two more keys belong to
Cadence's own scripts: `git.guard_bypass` (`orchestration/hooks/git-approval-gate.sh:191`, read by
`git-guard.mjs`) and the git config key `cadence.publishForVerification` (`Sources/Helm/CadenceConfigCheck.swift:65`,
read by `git-publish.mjs`).

### `.planning` files Helm reads itself

`.planning/ROADMAP.md`, `PROJECT.md`, `CAPTURE.md`, `debug/`, `seldon/`, `records/state.json` (`"path":"agile"`),
`phases/<N>/CONTEXT.md`, `phases/<N>/PLAN(-k).md`, `phases/<N>/UAT.md` (`fields_version` 1),
`phases/<N>/records/reports/plan-<k>.md` (`Sources/Helm/CadenceAgile.swift:21`, `ContextScreenStore.swift:19`,
`ExecuteReport.swift:56`, `PlanReviewStore.swift:66-89`, `UATFile.swift:38`, `UATScreenStore.swift:27`,
`MilestoneCapture.swift:16`, `CadenceHealth.swift:75`, `WorkflowStore.swift:547`, `WorkflowDispatch.swift:84-169`).
Every seam answer Helm parses was run against this repository on 5.1.2: `status`, `audit`,
`criteria-coverage`, `capture-sections`, `uat status`, `plan-overlap`, `replay-check` and `trace render` give
every key Helm reads.

## Changelog verdicts, 5.0.0 to 5.1.2

### 5.1.2

- Every release gets its own branch `release/v<version>`, `release close` replaces `release forward`, setup
  asks no branch name: **fixed**. Helm calls no `release` subcommand. The agile panel and `--cycle-open` now
  read the open release from `git.release_branch_name`, which 5.1.2 sets and clears.
- Fixes work between releases (`fix-branch`, `pull-in`): **no effect**. Helm calls neither.
- An old `git.release_branch_name` is refused (`release-branch-old-name`): **no effect**. Helm only reads the
  key. An old name still shows as the release until the user unsets it, as Cadence says.

### 5.1.1

- A plan its revision fixed goes on to the build (`## REVISION COMPLETE`): **no effect**. Agile workflow only.

### 5.1.0, Changed

- `/cad-agile` asks top or bottom for a new epic (`epic intake --at`): **no effect**. Helm sends only
  `/cadence:cad-agile [--brief .planning/seldon/<slug>]`, which the skill still takes.
- A todo carried in a switch is named by its first sentence: **no effect**.
- `agile.mjs backlog edit`: **no effect**. Helm does not call it.
- A fix to an uncommitted record settles a finding: **no effect**.
- Refinement's sizes ask carries the stories: **no effect**.
- Refinement names a cut story's fields: **no effect**.
- Planner and plan reviewer are told how a story builds: **no effect**.
- Every phase is planned inside one workflow (`plan-prep`, `plan-step`, the `Workflow` tool): **no effect**.
  Helm dispatches `/cadence:cad-plan` to a worker and denies it no tool. Phase 4 was planned this way on
  2026-12-15 (`e29fbbf6`). Helm reads the same `PLAN-k.md` files and `plan-overlap`.
- The planner runs its Verify commands and checks outside tools against their docs: **no effect**.
- Every agile story is planned inside one workflow: **no effect**.
- The planner writes a story's plan to a file (`story edit --plan-file`): **no effect**.
- An agile story's advisory diff review is `REVIEW-diff-<first>-<last>.md`: **no effect**. The old path's
  names, which Helm reads, are unchanged.
- Uncommitted work no longer blocks a story's check: **no effect**.
- A host worktree (`.claude/worktrees/`) no longer blocks a story's check: **no effect**. It helps Helm,
  whose workers live there.
- A side-by-side agile wave builds through one workflow: **no effect**.
- The risk gate counts recorded ranges (`plan-range`, `records/ranges.json`): **no effect**. Helm calls
  neither `plan-range` nor `risk-check`, and its watcher ignores `.planning/records`.

### 5.1.0, Removed

- `workflow.inline_plan_threshold` and `/cad-plan --inline`: **no effect**. Helm never reads the key or
  sends `--inline`.
- Per-agent records, `trace suggest`, `trace window`, `planning.mjs reads`, the read and subagent trace
  hooks: **fixed**. Helm's suggest feature is removed. `trace render` still loads, but it now has no
  `roles` or `brackets`, so the Run record screen shows only the review counts from `outcomes`.
- `/cad-report` and `/cad-suggest` are deprecated: **fixed**. The `cad-suggest` chip and its dispatch row are
  removed. Helm never sent `/cad-report`.
- The six `workflow.max_dispatch_tokens.<role>` keys: **no effect**. Helm never read them.

### 5.0.0, Added

- `/cad-agile` adds an epic and asks setup once: **no effect**. Same hand-off line as above.
- Epics, sprints, stories and one backlog under `.planning/agile/`: **no effect**. Helm reads no agile record.
- `/cad-next` takes the agile path's next step: **no effect**. Helm shows the step word and sends no
  `/cad-next`. A chip for it is a possible later feature, not a break.
- Release branch off main and a branch per sprint: **fixed** (see 5.1.2 above).
- Sprint planning, sprint build, sprint review, `/cad-release`, the retrospective: **no effect**. Helm calls none.
- `/cad-agile` converts a 4.5.0 to 4.7.0 agile project: **no effect**.
- The old path stays supported beside the agile path: **no effect**. Helm's projects use the old path.
- A story in a nested repository goes through the same gates: **no effect**.

### 5.0.0, Changed

- The agile path is rebuilt around sprints: **fixed**. This replaced `agile.mjs next` with `step`, see break 2.
- `/cad-next` marks the safe point after each step: **no effect**.
- Four old-path workflow files read their later steps from section files: **no effect**. Helm reads no
  workflow file.
- A story's reviews follow the review settings: **no effect**.
- `/cad-release` leaves the manifest and CHANGELOG alone: **no effect**.
- `git.release_branch_name` names the agile branch: **fixed**. Helm now reads it.
- The docs describe both paths: **no effect**.

### 5.0.0, Fixed

- An agent with REPL batches its probes: **no effect**.
- A plan's own risk check needs an outcome for every range it fired on: **no effect**.
- The switch to the agile path asks `git check-ignore --stdin`: **no effect**.

## What the check does not prove

- It does not run Cadence against a live project. It proves that skills, agents, scripts, subcommands, flags,
  config keys and a few fixed strings exist. A changed JSON answer with the same flags passes. Break 2 was
  this kind. Run the board on a project after an update to see it.
- It does not read the Markdown formats of `UAT.md`, `CONTEXT.md` or the plan reports beyond `fields_version`.
