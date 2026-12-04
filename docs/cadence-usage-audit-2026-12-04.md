# Cadence usage audit: Helm orchestration vs Cadence 4.6.0

Date: 2026-12-04. Report only. No source, config or prompt file changed.

Paths:
- `CAD` = `~/.claude/plugins/cache/cadence/cadence/4.6.0`
- `H` = the Helm repo root (this worktree, base `2df5a01e`)
- `MAIN` = the project's main checkout (for local-only files)

Each finding has a tag: `adopt`, `consider` or `skip (why)`. Cost is S, M or L. Claims about Cadence cite plugin source, not the changelog alone.

## Quick wins (S cost, low risk)

1. **F2: Add `/cadence:cad-map` as a bare chip.** The code map is on in Helm's config, but it was never built. Helm itself recommends the switch.
2. **F4: Warn when `cadence.publishForVerification` is set.** That push goes around Helm's approval gate. It is unset today, so a check now costs little.
3. **F6: Add `/cadence:cad-spike` as a board line with one `arg`.** It has the same shape as the `cad-decision-review` line.

## Top 3 by value

1. **F1:** Cadence's run record is lost each time a worker worktree is removed. Helm's Run record view and `/cad-suggest` chip read data that stopped on 2026-11-19.
2. **F2:** The code map is on but never built. Every plan run says it is unbuilt.
3. **F3:** `/cad-land` runs inside the milestone worker's worktree. Its cleanup step probably cannot check out the base branch there. This is inferred from source and not observed.

## Settled decisions: verdicts

| Decision | Verdict |
|---|---|
| `git.auto_close` stays OFF (2026-11-28) | **Unchanged.** No new facts. `git-publish.mjs open`/`merge` run as a subprocess that no hook sees (`CAD/cadence-core/bin/git-publish.mjs:4`). That shipped in 4.5.0, before the decision, so it only supports OFF. |
| Code Mode blocked by the lean-ctx proxy (2026-12-01) | **Unchanged.** 4.5.2 only adds `REPL` to each agent's tools (`CAD/agents/cad-executor.md:4`). Code Mode still needs `CLAUDE_CODE_EXPERIMENTAL_CODE_MODE=1`, and Cadence adds no setting. Helm sets no such variable (no match in `H/orchestration` or `H/Sources`). |
| Keep `/cad-agile` off Helm projects until Helm has an agile guard | **Unchanged.** 4.6.0 adds only `clear-point.mjs --agile` (`CAD/skills/cad-agile/SKILL.md:47`). Nothing in 4.5.2, 4.5.3 or 4.6.0 adds a guard that Helm could use. |

## What each release changed (checked in source)

| Release | Change | Source | Touches Helm? |
|---|---|---|---|
| 4.6.0 | `clear-point.mjs` writes `{next}` to `$HEADROOM_CLEAR_POINT` at each "safe to /clear" point. With the variable unset, it does nothing. It never marks twice with no progress. | `CAD/cadence-core/bin/clear-point.mjs:1-9,126-153`. Called at `workflows/context.md:439`, `plan.md:599`, `execute.md:612`, `verify.md:445`, `new-project.md:529`, `adopt.md:401`, `skills/cad-agile/SKILL.md:47` | See F8 (skip) |
| 4.5.3 | Docs moved out of the plugin. No command, agent or setting changed. | `CAD/CHANGELOG.md:30-36`. The plugin has no `docs/` folder (`ls CAD`). | No. Helm reads no plugin docs (no `INTERNALS`/`docs` match in `H/orchestration`, `H/Sources` or `~/.claude/cadence-local-patches`). |
| 4.5.2 | `REPL` in every agent's tools, for Code Mode | `CAD/agents/cad-executor.md:4` | No (settled) |
| 4.5.0 / 4.5.1 | The agile path, a git-guard that asks on PR create/merge, `git-publish.mjs` open/merge, `verify-publish` | `CAD/cadence-core/bin/git-publish.mjs:1-9`, `CAD/hooks/hooks.json` (git-guard on `Bash` only) | F4, F12 |

## Helm's Cadence touch points

| Helm file:line | What it uses |
|---|---|
| `H/orchestration/prompts/task-drafting-mode.md:233` | Board allowlist of 14 skills: context, plan, execute, verify, milestone, audit, health, suggest, coverage, minimalism-review, decision-review, config, agile, land |
| `H/orchestration/prompts/task-drafting-mode.md:238-245` | Field rule per skill |
| `H/orchestration/prompts/task-drafting-mode.md:253-260` | `/cad-config` chip values (7 key=value pairs, including `planning.code_map=true`) |
| `H/orchestration/prompts/task-drafting-mode.md:300` | `/cad-notion-push` after merge-review. Says not to rely on `cad-phase-boundary`. |
| `H/Sources/Helm/WorkflowDispatch.swift:80-84` | `chipTable`: audit, health, suggest, coverage, minimalism-review, decision-review, config |
| `H/Sources/Helm/WorkflowStore.swift:396-405` | `landMilestone` sends `/cadence:cad-land` to the live milestone worker |
| `H/Sources/Helm/PlanNoteMessage.swift:24` | Tells a worker to run `/cadence:cad-plan-review N` after a plan note |
| `H/Sources/Helm/CadenceLocator.swift:17-36` | Finds `planning.mjs`, `config.mjs`, `agile.mjs` from `installed_plugins.json` |
| `H/Sources/Helm/CadenceStatus.swift:26` | `planning.mjs status` |
| `H/Sources/Helm/CadenceConfig.swift:11-13,31` | `config.mjs get`: `workflow.skip_discuss`, `workflow.plan_check`, `roles.*.{model,effort}` |
| `H/Sources/Helm/CadenceConfigCheck.swift:30-38` | Recommended values, including `planning.code_map=true` at line 34 |
| `H/Sources/Helm/RunRecordRender.swift:12` | `planning.mjs trace render [--phase N]`, run in the project folder |
| `H/Sources/Helm/CadenceSuggest.swift:15-17`, `RunRecordSuggest.swift:25` | `planning.mjs trace suggest`, run in the project folder |
| `H/Sources/Helm/ExecuteCadence.swift:28,38` | `replay-check`, `plan-overlap` |
| `H/Sources/Helm/UATStatus.swift:43` | `planning.mjs uat status` |
| `H/Sources/Helm/CadenceHealth.swift:37` | `planning.mjs capture-sections` |
| `H/Sources/Helm/MilestoneAudit.swift:39-41` | `planning.mjs audit`, `criteria-coverage` |
| `H/Sources/Helm/CadenceAgile.swift:21,34` | `records/state.json` path check, `agile.mjs next` |
| `H/Sources/Helm/PlanReviewStore.swift:13,86,97` | Checks that `REVIEW-plan*.md` exists. Never parses it. |
| `H/orchestration/lib/dispatch-task.sh:189-222` | `state.json`, `planning.mjs status`, `agile.mjs next` for `--cycle-open` |
| `H/orchestration/lib/typed-command-gate.js:24-39,81-115` | `config.mjs get workflow.skip_discuss`, `audit`, `criteria-coverage`, `status` |
| `H/orchestration/hooks/git-approval-gate.sh:106-136` | Skips the PR hold on Cadence >= 4.5 for `Bash` calls only |
| `H/orchestration/merge-review.sh:211-238` | Folds `.planning` changes, then `git worktree remove` |
| `H/orchestration/lib/dispatch-task.sh:733,1012` | `git worktree remove --force` on kill and failed start |

Not used anywhere in Helm: `clear-point`, `git-publish`, `land-cleanup`, `deferred`, `testing.*`/`test-policy`, review providers, `git.integration_branch`, `/cad-report`, `/cad-map`.

## Findings, ranked

### F1. The run record dies with each worker worktree — `adopt`, cost M, risk low

- **Cadence:** Every trace writer finds the project root by walking up from its `cwd` to the first folder that holds `.planning` (`CAD/cadence-core/bin/lib/git-segments.mjs:158-167`). `subagent-trace.mjs` passes the hook's `cwd` (`CAD/cadence-core/bin/subagent-trace.mjs:33-35`). There is no variable that moves the records folder. `.planning/records/.gitignore` ignores `trace.jsonl` and `reads.jsonl`, so git never carries them.
- **Helm today:** Each stage worker runs in `.claude/worktrees/<label>/`, which holds a tracked `.planning`. So the trace goes into the worktree. `merge-review.sh:233-234` then runs `git worktree remove`, which deletes ignored files. `dispatch-task.sh:733` does the same with `--force`. Helm reads the record only from the main checkout (`RunRecordRender.swift:12-16`, `CadenceSuggest.swift:17`).
- **Evidence:** `MAIN/.planning/records/trace.jsonl` holds 884 events from `2026-10-28T15:35` to `2026-11-19T21:59`, the last one a `cycle_boundary`. Phases ran after that date: `d7ff852a docs(2): phase 2 summary`, `76311fec docs(1): phase 1 summary`, `9c77e1ff feat(1): ... (phase 1 executed)`. None of their events are in the main trace.
- **Gap:** The Run record view, the `/cad-suggest` chip and the priced-pair config fixes show nothing for the v0.2.0 and slash-commands cycles. `/cad-report` and `/cad-progress --trace` have the same problem in the main checkout.
- **Change:** In `teardown_session`, before `git worktree remove` (`merge-review.sh:233`), append the worktree's `.planning/records/trace.1.jsonl`, `trace.jsonl` and `reads*.jsonl` to the same files in the main checkout. Do the same before the `--kill` removal. Sort the appended lines by `ts`, or append in worktree order and accept the order. Commit nothing, because the files stay ignored.
- **Risk:** `trace render --phase N` counts phase N only within the current cycle, using `cycle_boundary` events (CHANGELOG 4.2.0. The source is `CAD/cadence-core/bin/planning/trace.mjs`, not read line by line here). An event appended after a later boundary can count against the wrong cycle. Test this with one real worktree trace before you rely on it. Not checked: whether execute-wave executors in nested worktrees write a third copy.

### F2. Code map on, never built, no way to build it from Helm — `adopt`, cost S, risk low

- **Cadence:** `/cad-map` builds the map only with `planning.code_map` on. It prints the readers and bytes, then waits for a typed yes in the next message (`CAD/cadence-core/workflows/map.md:3,11,25`). It runs the `cadence:code-map` workflow (`CAD/skills/cad-map/SKILL.md` allowed-tools). Each `/cad-plan` and `/cad-context` runs `codemap scan` and prints "Code map: {stale} stale, {unbuilt} unbuilt. /cad-map builds or refreshes it." (`CAD/cadence-core/workflows/plan.md:203-206`, `context.md:166`). Facts live in `.planning/records/codemap/` (`CAD/cadence-core/bin/planning/codemap.mjs:4`).
- **Helm today:** `.planning/config.json` has `"code_map": true` since `7736afca` (2026-11-18). `MAIN/.planning/records/codemap/` does not exist. Helm recommends the switch (`CadenceConfigCheck.swift:34`) and offers it as a chip value (`task-drafting-mode.md:256`). `/cad-map` is not on the allowlist (`task-drafting-mode.md:233`) or in `chipTable` (`WorkflowDispatch.swift:80-84`).
- **Gap:** The user turned on a feature that Helm cannot run, so planners get no map.
- **Change:** Add `/cadence:cad-map` to the allowlist and `chipTable` as `.bare` (no phase, no arg). The user types "yes" in the worker's message box. Another option is to turn `planning.code_map` off and remove it from the recommended list.
- **Risk:** Low. The worker's one turn ends waiting for "yes", which is normal for a worker. The first build starts several readers, up to `parallelization.max_concurrent_agents` (3 here), so it costs tokens.

### F3. `/cad-land` cleanup inside a linked worktree — `consider` (verify first), cost M, risk medium

- **Cadence:** After a land, `cad-land` asks `land-cleanup.mjs cleanup --base <base>`. Unless that answer says skip, it runs `git checkout <base>` and `git pull` (`CAD/skills/cad-land/SKILL.md:305-311`). The branch reap goes through `git-publish.mjs reap` (`SKILL.md:336-345`). `land-cleanup.mjs` and `lib/close-decision.mjs` contain no worktree logic (a grep for `worktree` finds 0 lines).
- **Helm today:** `landMilestone` sends `/cadence:cad-land` into the milestone worker (`WorkflowStore.swift:396-405`), whose folder is a linked worktree on `session/<label>`. `main` is checked out in `MAIN`.
- **Gap (inferred, not observed):** Git refuses to check out a branch that another worktree already uses. So the checkout, pull, tag-after-merge and reap steps would fail or be skipped in the worker. Then `merge-review.sh` does its own cleanup.
- **Change:** First, check one real `cad-land` transcript from the 2026-12-04 land. If it failed, either run `/cad-land` from the main-checkout session (the orchestrator), or tell the worker to stop at the publish step and leave cleanup to `merge-review.sh`.
- **Risk:** Medium. Tag creation sits in the same step, so a skipped checkout can also skip the release tag.

### F4. A verification push can go around Helm's gate — `adopt` (as a check), cost S, risk low

- **Cadence:** Under a testing policy, `/cad-verify` pushes the current non-protected branch with `git-publish.mjs verify-publish` (`CAD/cadence-core/workflows/verify.md:284-292`). This runs as a subprocess, so no PreToolUse hook sees it (`git-publish.mjs:4`). Only `cadence.publishForVerification` in the repo's own `.git/config` allows it (`git-publish.mjs:8`). `/cad-config --testing` sets that after a yes (`CAD/cadence-core/workflows/config-testing.md:100-111`).
- **Helm today:** `git-approval-gate.sh` holds every `git push` it can see (`:139-143`). `git config --local --get cadence.publishForVerification` in `MAIN` returns exit 1 (unset). No Helm code reads it.
- **Gap:** If the user ever says yes in `/cad-config --testing`, worker pushes skip the hold card. That breaks the "every push needs approval" rule in the user's CLAUDE.md.
- **Change:** Show a health or config-check warning when the key is `true`. Also tell the orchestrator prompt to keep the key unset or to warn the user.
- **Risk:** Low. It is a read-only check.

### F5. No testing policy on Helm — `consider`, cost M, risk low

- **Cadence:** `/cad-config --testing` writes `testing.scope`, `testing.coverage`, `testing.required_jobs` and `testing.strong_areas` (`CAD/cadence-core/workflows/config-testing.md`). `planning.mjs test-policy` is a subcommand (`CAD/cadence-core/bin/planning.mjs:91`). `cad-plan` puts a `<testing_policy>` block in the planner prompt (`CAD/cadence-core/workflows/plan.md:196-198`). `cad-verify` records `pending_ci` items against required CI jobs (`verify.md:284-296`).
- **Helm today:** `.planning/config.json` has no `testing` key. The `/cad-config` chip accepts only 7 fixed `key=value` pairs (`task-drafting-mode.md:253-262`), so it cannot pass `--testing`.
- **Change:** Run `/cad-config --testing` once in a terminal session. A chip is not needed for a one-time setup. Answer "no" to publishing (see F4).
- **Risk:** Low. Plans may add CI tasks when no CI job enforces the policy (`plan.md:196`).

### F6. `/cad-spike` as a board line — `consider`, cost S, risk low

- **Cadence:** `cad-spike` takes one argument (the question) and writes a `SPIKE.md` verdict (`CAD/skills/cad-spike/SKILL.md`, argument-hint). It may ask questions through `AskUserQuestion`, which Helm shows as a card.
- **Helm today:** `.planning/spikes/` exists in `MAIN`, but spikes start by hand. Not on the allowlist.
- **Change:** Add `/cadence:cad-spike` with no `phase` and one `arg`, like `cad-config` (`task-drafting-mode.md:241`).

### F7. `/cad-docs-verify` as a bare chip — `consider`, cost S, risk low

- **Cadence:** It defaults to README plus `docs/`, reports each claim as accurate, stale or unverifiable, and rewrites nothing (`CAD/skills/cad-docs-verify/SKILL.md`).
- **Helm today:** Not on the allowlist. Helm's `docs/` and README change often.
- **Change:** Add it as `.bare`. The value is low unless docs drift becomes a problem.

### F8. `HEADROOM_CLEAR_POINT` for workers — `skip`

- **Cadence:** The mark goes out only at a command's done step, and it names the next stage command, for example `/cadence:cad-verify <N>` (`CAD/cadence-core/workflows/execute.md:605-613`). It does not clear in the middle of a long stage.
- **Helm today:** Each stage is its own worker, and the board dispatches the next stage (`WorkflowDispatch.swift:11`). A worker ends with `/om-wrap-up`, `--mark-done` and `SendMessage`.
- **Why skip:** (1) An auto-clear that runs the next stage in the same worker would bypass Helm's stage routing and its per-stage model and effort (`StageRouting.swift:5-40`). (2) It would cut the worker's finishing order. (3) The installed Headroom (`headroom` 0.45.0, `~/.local/share/uv/tools/headroom-ai`) has no code that reads `HEADROOM_CLEAR_POINT` or `clear_point` (grep finds nothing). Helm uses Headroom only as a proxy on port 8787 (`H/orchestration/launch-claude.sh:656-661`). So the variable would do nothing today.
- **Re-check if:** a Headroom release reads the file, and Helm wants one worker to run several stages in sequence.

### F9. Cross-model reviewers — `consider` (user decision), cost M, risk medium

- **Cadence:** `review.reviewers`, `review.key_file` and `review.providers.{openai,gemini,deepseek}.tiers` (`CAD/cadence-core/templates/config.json`). `/cad-config` configures providers interactively (skill description).
- **Helm today:** `reviewers: ["claude-subagent"]` and no key file. No chip exposes this.
- **Gap:** Every review uses the same model family. That is a choice, not a defect.
- **Change:** Only if the user wants a second model family. It needs an API key and adds cost per review. Set it up with `/cad-config` in a terminal, not a chip.

### F10. Review adjudication in the Run record view — `consider` after F1, cost M, risk low

- **Cadence:** The trace holds `adjudication`, `gate_pass` and `risk_check` events (`MAIN` trace counts: 2, 8 and 49).
- **Helm today:** `PlanReviewStore` checks only that `REVIEW-plan*.md` exists (`PlanReviewStore.swift:93-97`). It does not show what reviews caught or refuted.
- **Change:** After F1, show the counts from `trace render` (or `/cad-report`) next to the review chip. Not checked: which fields `trace render` returns for these events.

### F11. Skills not worth a chip or a stage — `skip`

| Skill | Why skip |
|---|---|
| `cad-report` | Helm already renders `trace render` itself (`RunRecordRender.swift:12`). The report is prose for a terminal, and it stops on agile projects (`CAD/skills/cad-report/SKILL.md` process). Fix F1 first. |
| `cad-progress` | The board is Helm's progress view. `--trace` duplicates the Run record view (`CAD/cadence-core/workflows/progress.md:120-129`). The resume offer is interactive. |
| `cad-why` | It answers a code question at one `file:line` and prints text verbatim (`CAD/skills/cad-why/SKILL.md`). It is not a project-state action. Use it from the slash menu. |
| `cad-plan-review` | Already used. Helm tells the worker to run it after a plan note (`PlanNoteMessage.swift:24`), and `/cad-plan` runs it itself. |
| `cad-undo` | `disable-model-invocation: true` (`CAD/skills/cad-undo/SKILL.md:5`), so a dispatched worker cannot start it. It reverts commits, so a human should type it. |
| `cad-pause` | It writes a WIP commit and a paused cursor in the current checkout (`CAD/skills/cad-pause/SKILL.md` step 2). In a worker worktree, that cursor reaches main only at merge. The worker's finishing order already covers a stop. |

### F12. Seams that still match — no change

| Seam | Verdict |
|---|---|
| `git-approval-gate.sh` vs git-guard 4.6.0 | **Matches.** The gate skips the PR hold for Cadence >= 4.5 on `Bash` only (`git-approval-gate.sh:113-136`). git-guard is still registered on `Bash` only (`CAD/hooks/hooks.json`). 4.6.0 changed no git-guard code (CHANGELOG 4.6.0 lists only clear-point). |
| `dispatch-task.sh` plugin lookup | **Matches.** `installed_plugins.json` → `installPath` still points at `cadence-core/bin/planning.mjs` and `agile.mjs` in 4.6.0. |
| `cad-phase-boundary` / `/cad-notion-push` | **Unchanged.** The hook now matches `ctx_patch` too (`~/.claude/settings.json:173`), but its log still dies with the worktree. The prompt already says not to rely on it (`task-drafting-mode.md:300`). |
| `planning.mjs deferred` (`record`/`list`/`carry`, `CAD/cadence-core/bin/planning.mjs:111-119`) | **No gap.** It serves the review `deferred` gate (`CAD/cadence-core/references/triage-gate-deferred.md`). Helm lists audit deferrals (`MilestoneAudit.swift:68-71`). A Helm view of the queue adds little. |
| `land-cleanup.mjs` | See F3. |
| `git.integration_branch` (`"milestone"`) | **No gap seen.** Helm works on `session/<label>` branches and lands through merge-review. No Helm touch point. Not traced through `git-branch.mjs` in depth. |
| `git.guard_bypass` | The template default is `true` (`CAD/cadence-core/templates/config.json`). Helm's config has no such key, so Cadence's own default applies. No Helm change, because the Helm gate is the push rail. |

## Not checked

- The full Swift tree beyond targeted searches.
- Whether nested execute-wave worktrees write a separate trace (F1).
- A real `cad-land` transcript in a worker (F3).
- The fields that `trace render` returns for adjudication events (F10).
