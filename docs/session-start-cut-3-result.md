# Cut 3 result: load path-scoped worker rules on demand

**Decision: keep.** The first request is about 8,900 tokens smaller. The bench score did not drop. Every code worker opened matching rule files, or passed their paths to a subagent.

## What changed

`orchestration/lib/worker-rules.sh` no longer puts a rule file with `paths:` frontmatter into the system prompt. It lists the file with its patterns. The worker reads the file when it touches a matching file. Rule files without `paths:` are still included in full.

## Numbers

All runs: Opus, effort medium, Claude Code 2.1.358, 2026-12-24. Base tree `b4c2ceaa`. The user moved the test from Sonnet to Opus before any run.

First request (input + cache read + cache write of the first reply):

| Run | Base | Change | Difference |
|---|--:|--:|--:|
| 6 bench tasks, mean | 58,977 | 50,072 | -8,905 |
| Swift sample task | 59,249 | 48,658 | -10,591 |

Rules text built for the Helm project: 57,409 bytes before, 33,408 bytes after.

Bench, 1 repetition per cell (record `bench/predictions/f6b409ee6b91`):

| | Base | Change |
|---|--:|--:|
| Checks passed | 45 of 45 | 45 of 45 |
| Cost | $3.42 | $3.11 |
| Tokens | 3,809,350 | 3,467,762 |

The 2 sample workers cost $0.54 (base) and $0.70 (change). Total spend for this test: $7.77.

## Do workers read and follow the rules?

- 6 of 6 changed bench workers read rule files or passed their paths to a subagent.
- The Swift sample worker read all 5 Swift rules and all 4 `common` rules before it edited.
- Its result used Swift Testing and typed throws, as the Swift rules ask. It told its code subagent to use both.
- The base worker also used both. This sample therefore does not show that the rules changed the code.
- Shortened `CLAUDE.md`, rule "Surgical Changes": both sample workers left the unused `oldMinutes` function in place and named it in the report.

## Limits

- **A real Helm worker is not measured yet.** The bench project has no Helm `CLAUDE.md` or memory index. Against the 65,694 tokens of 2026-12-24 (Sonnet, 1 session), the estimate is about 56,800. Check the first Helm worker after the merge.
- **The saving is smaller for code workers.** The changed bench workers read 0 to 16,738 characters of rule text in their main session. The Swift worker read 29,785. That text is cached per worker, not shared, so it costs more per token than the system prompt did. A worker that reads every matching rule can lose the whole saving.
- **Subagents:** I did not verify that subagents read the rule files.
- **Small sample:** 1 repetition per cell. A 9% cost difference is inside the noise.
- A pattern such as `**/.claude/**` must match the path from the repository root. The pointer says so, because Helm worktrees are under `.claude/`.

## The safer half

I did not use it. The task asks for it only if workers skip the rules or the bench gets worse. Neither happened. If real code workers cost more after the merge, put the 4 `common` rule files back into the prompt first. Almost every code task reads them.
