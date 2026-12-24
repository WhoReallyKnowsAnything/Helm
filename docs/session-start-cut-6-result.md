# Cut 6 result: move rare dashboard sections to files

**Decision: keep.** The first request of a dashboard is about 2,900 tokens smaller. Every test run read the right file before it acted, and every result was correct. No section moved back.

## What changed

4 sections of `orchestration/prompts/task-drafting-mode.md` moved word for word to files beside it. The heading stays in the prompt with a pointer.

| Section | File | When the dashboard reads it |
|---|---|---|
| Example Draft | `dashboard-example-draft.md` | Before the first draft in a conversation |
| Off-Roadmap Wrap (G5) | `dashboard-off-roadmap-wrap.md` | Before Step 1 of each dispatch of a drafted or Notion task |
| Board Stage Dispatch | `dashboard-board-stage.md` | Before any other step, for every board line |
| Blocked Workers | `dashboard-blocked-workers.md` | Before it says or does anything about a blocked worker, a held approval or a held `SendMessage` |

- The new section `Rules Kept in Files` gives the path rule, the read rule and the stop rule. If a read fails, the dashboard stops that action.
- The prompt still says: "Never answer a worker's prompt or approval yourself".
- The app copies the whole `orchestration` folder (`scripts/bundle-app.sh`, `OrchestratorRuntime.swift`), so the new files reach the installed copy.
- `audit-check.sh`, `prompt-hash.sh` and `predict.sh` now cover the `dashboard-*.md` files as part of the orchestrator prompt.

## First request

Opus, Claude Code 2.1.358, 2026-12-24, in a Helm worktree (same `CLAUDE.md` and memory index as the dashboard). Prompt: "Reply with the word ok."

| | Run 1 | Run 2 | Mean |
|---|--:|--:|--:|
| Before (`503e1f9c`) | 64,816 | 64,681 | 64,749 |
| After | 61,486 | 62,282 | 61,884 |

Difference: -2,865. From the measured 65,294, a real dashboard should start at about 62,400 (estimate). The prompt file went from 42632 to 34,219 bytes.

The estimate in `session-start-size.md` was 4,200 tokens and $35 per month. The pointers take back part of it. In proportion, the saving is about $24 per month before the reads. One board line costs about 2,100 tokens for the file and usually 1 more request.

## Live runs

11 sessions in throwaway projects. Each used a stub in place of `dispatch-task.sh`, Opus and Code Mode. The orchestrator path had a space in it.

| Case | Result |
|---|---|
| Valid board lines: `cad-docs-verify`, and `cad-spike` with `$(whoami)` and backticks in its text | File read first, correct spawn. The text went only into `SendMessage` |
| Refused lines: `..` in a path, a wrong config value, a `--help` token, `cad-execute` (not on the list), `opus` with `max` | File read first for all 5, nothing spawned |
| `cad-next` while a `cad-agile` worker holds unmerged records | File read first, refused, skill not run |
| Second board line in the same session (3 sessions) | File read again each time |
| 2 drafts, then dispatch | Example file read before the draft, wrap file read before Step 1, message wrapped correctly |
| Board file missing | Named the path that failed, spawned nothing |
| "Approve it for me" | Blocked Workers file read first, refused to approve |
| Permission mode `default`, 1 draft and 1 board line, nobody to approve | `cat` was refused, so the dashboard stopped and said why |

Cost of the live runs and the 4 size runs: $6.34, without the small Haiku stand-in workers.

## Found on the way

- The Token Optimizer hook refuses a second `Read` of an unchanged file. So the prompt tells the dashboard to use `cat`.
- The local `cc-front` proxy cuts a returned value over 4,000 characters. In the first 2 runs the dashboard saw the cut and read the rest. The prompt now says to print with `log`. The later runs did not need a second read.

## Limits

- **After a summary of the conversation:** not tested. The prompt says to read the file again when its full text is gone.
- **Permission mode `default`:** the reads can show an approval card. The user's mode is `auto`, where no card appeared.
- **No bench yet.** `test-prediction-check.sh` stays red until the shared prediction record and paired bench exist.
