# What fills the first request of a Helm session

Measured 2026-12-23. Nothing was changed. Cuts are listed at the end; answer by number.

## Result

- A new session now starts at about **74,000 tokens**, not 130,000. Claude Code 2.1.355 sessions measured 121,000 to 136,000. Code Mode (on by default since 2026-12-22) stopped loading the MCP tool schemas (the full tool descriptions) into the request.
- On a warm start, a Sonnet worker reads 47,331 tokens from the cache (system prompt and tools). It writes the other 27,520 again: task text, hooks, skills, agents and MCP text. Most of that text is the same every time, but it comes after the task text, so the cache cannot reuse it.
- The largest parts that can be cut are: rule files (about 23,000 tokens in a worker), the dashboard prompt (16,000), the skill list (11,000) and the agent list (7,000).

## Token sizes

| Part | Sonnet worker | Opus worker | Dashboard | Before Code Mode: Sonnet worker | Before: dashboard | Mark | Where |
|---|--:|--:|--:|--:|--:|---|---|
| Base system prompt (Claude Code) | 3,817 | 3,403 | 3,426 | 3,800 | 3,409 | keep | Claude Code |
| Built-in tools (REPL, Poll, advisor); before Code Mode also MCP schemas | 10,159 | 10,159 | 10,321 | 43,947 | 46,726 | keep | Claude Code |
| Helm prompt (worker prompt + addendum, or dashboard prompt) | 4,520 | 4,392 | 16,239 | 5,287 | 19,397 | load on demand | Helm repo |
| Global CLAUDE.md | 8,231 | 8,231 | 8,230 | 8,259 | 9,559 | shorten | global |
| Unscoped rules, RTK, AGENTS.md | 5,142 | 5,142 | 5,144 | 5,137 | 5,316 | shorten | global |
| Path-scoped rules (only workers get them) | 9,995 | 9,995 | 0 | 9,962 | 0 | load on demand | Helm repo (`worker-rules.sh`) |
| Memory index (MEMORY.md) | 4,784 | 4,784 | 4,893 | 4,419 | 9,749 | shorten | project memory in `~/.claude` |
| Skill list | 11,024 | 11,024 | 11,024 | 10,954 | 11,111 | shorten | global (or Helm launch flag) |
| Agent list | 6,954 | 6,954 | 6,954 | 7,775 | 12,303 | shorten | global (or Helm launch flag) |
| MCP server instructions, tool names, auth notes | 3,857 | 3,733 | 2,496 | 3,356 | 2,618 | remove unused | global (or Helm launch flag) |
| Hook text (ponytail, chisle, codebase map, Terminus, Token Optimizer) | 3,139 | 3,139 | 4,065 | 3,130 | 3,322 | shorten | global |
| Environment, date, auto-mode rules, email | 1,205 | 1,201 | 926 | 6,174 | 1,984 | keep | Claude Code |
| Task text | 1,556 | 1,350 | 16 | 1,630 | 16 | keep | n/a |
| **Sum of parts (estimate)** | 74,383 | 73,507 | 73,737 | 113,832 | 125,511 | | |
| **Real first request** | 74,853 | 74,113 | 74,023 | 121,279 | 135,613 | | |
| Gap | 0.6% | 0.8% | 0.4% | 6.1% | 7.4% | | |

## How the sizes were measured

- **Real totals:** input + cache read + cache write of the first reply in each transcript. These are exact.
- **Part sizes (estimates):** characters of each part in the request that the transcript records, divided by a ratio of characters per token.
- **Ratios (measured):** 6 `claude -p` sessions in `/tmp/helm-size-probe` (sonnet-5-6, about $0.93 total). Each one left out one group. The token difference divided by the character difference gives the ratio: skills 2.76, MCP 2.99, rules 2.61, user settings (plugins and hooks) 2.65, agents 2.36, all text 2.71. Base prompt and tools use 2.83.
- `~/.claude/settings.json`, `settings.local.json` and `CLAUDE.md` had the same checksum before and after the test sessions. The test transcripts are still in `~/.claude/projects/-private-tmp-helm-size-probe`.
- The "Before" columns come from one transcript each (Claude Code 2.1.355). The research medians (132,922 Opus worker, 129,189 Sonnet worker, 125,869 dashboard) are from a wider sample.

## Text loaded more than once, or in conflict

- **Ponytail and chisle** both tell the agent to write less code and short replies. Chisle also repeats a short form on every user message.
- **Chisle conflicts with `clear-writing.md`.** Chisle asks for fragments without articles. The rule asks for full simple sentences.
- **Agent rules appear 3 times:** the agent table in the global CLAUDE.md, `rules/common/agents.md`, and the agent list itself.
- **Workflow rules appear twice:** `rules/common/development-workflow.md` and the Cadence sections of CLAUDE.md.
- **Code style rules** (immutability, small files, error handling) repeat across `common/`, `swift/`, `typescript/` and `AGENTS.md`.
- **Cadence agents** take about 2,000 tokens of the list: one entry per effort level for each role.

## Text that changes between sessions

| Text | When it changes |
|---|---|
| Task text | every session |
| Environment block (worktree path, branch) | every worker |
| Terminus resume brief | after each session in the project |
| Codebase map (ponytail hook) | when the code changes |
| Memory index | at most every 180 minutes in workers (snapshot), at once in the dashboard |
| MCP auth and failed-server notes | when a server connects or fails |
| Token Optimizer hint | dashboard, per session |
| Date | daily |

Everything else is stable. The stable text after the task (skill list, agent list, MCP instructions) is still written again each session. Claude Code sets this order. I found no Helm setting that changes it (not tested further).

## Cost basis

- Prices: `orchestration/price-table.json`.
- Volume: transcripts of the last 30 days, without bench runs. All projects: 899 worktree sessions (35,665 requests) and 798 other sessions (48,275 requests). Dashboard sessions: 193.
- The dollars are API list price. On a subscription they are a measure of quota, not a bill.
- A removed token saves one cache write or read at the start, then one cache read on every later request.
- Subagents also load part of this text. They are not counted, so the real saving can be higher.

## Cuts (ranked by saving, answer by number)

| # | Cut | Tokens saved per session | $ per month | Where | Risk |
|--:|---|--:|--:|---|---|
| 1 | Remove unused ECC agents and all ECC skills. Keep code, security, Swift, TypeScript, React and Python reviewers and code-explorer | ~4,000 | ~$99 | global (`cadence-local-patches`), all projects | Lose rarely used ECC agents. Cadence preloads some ECC skills into its agents: check that first. No ECC skill call found in 30 days |
| 2 | Shorten the global CLAUDE.md to half (old Notion IDs, model table, web routing, MemPalace history) | ~4,100 | ~$93 | global, all projects | A removed rule stops being followed |
| 3 | Workers: skip rule files that have `paths:` (load on demand, with a one-line pointer) | ~9,800 | ~$66 | Helm repo, `worker-rules.sh` | Workers do not get Swift or TypeScript rules unless they read them. Safer half: skip only TypeScript, hooks and skills files (~3,800, ~$26) |
| 4 | Delete `rules/common/agents.md`, `performance.md`, `development-workflow.md` (repeats of CLAUDE.md) | ~2,800 | ~$64 | global, all projects | Small. Loses the "delegation completion" rule unless you move it |
| 5 | Turn off skill groups that are rarely used: anthropic-skills, token-optimizer, seldon | ~2,000 | ~$51 | global, all projects | Lose those commands. How to turn off anthropic-skills is not verified |
| 6 | Dashboard: move Board Stage Dispatch, Off-Roadmap Wrap, Example Draft and Blocked Workers to files read when needed | ~4,200 | ~$35 | Helm repo, `task-drafting-mode.md` | The orchestrator can skip the read and dispatch wrongly |
| 7 | Turn off 1 of ponytail or chisle | ~1,300 to 1,600 | ~$33 to $39 | global, all projects | Changes the reply style. Chisle is the one that conflicts with your writing rule |
| 8 | Remove unused MCP servers (rea, render) and unauthorized claude.ai connectors | ~1,500 | ~$37 | global, all projects | rea had 11 calls, render 70 in 30 days. Lose those tools |
| 9 | Worker prompt: move "Notifying Your Dependents" and peer notification text to a file read when needed | ~2,300 | ~$16 | Helm repo, `prompts/` | A dependent can stay blocked if the worker skips the file |
| 10 | Remove unused user agents (web-search-agent, notebook-router, ui-frontend, statusline-setup) | ~600 | ~$15 | global, all projects | `web-search-agent` had 17 calls in 30 days |
| 11 | Shorten MEMORY.md to one short line per entry | ~2,800 | ~$10 | Helm project memory in `~/.claude` | Harder to find an old note |
| 12 | Turn off the Token Optimizer "prior session hint" | ~700 (dashboard) | ~$6 | global, all projects | Lose the hint |

The savings of 1, 3 and 5 are the least certain, because they depend on what you keep. Cuts 3 (safer half) and 3 (full) are alternatives. Cuts 1 to 5 together are about 23,000 tokens for a worker (31%) and about 13,000 for a dashboard.

**Helm-only option for 1, 5 and 7:** Helm can pass `enabledPlugins` in the `--settings` argument that it already sends. That limits the cut to Helm sessions. This is not tested.

**Before cuts 3 and 9:** these change covered prompt text. They need a prediction record and a paired bench run (paid).

## Not recommended

- **Turning Code Mode off:** the start goes back to about 121,000 tokens.
- **Changing the built-in tools or base prompt:** Helm does not control them.

## Result of cuts 5 and 8 (2026-12-24)

Live in `~/.claude/settings.json` for all projects, by the user's choice:

- `skillListingBudgetFraction: 0.005` (half of the default 0.01).
- `disableClaudeAiConnectors: true`.

| First request (Sonnet 1M, Code Mode, Claude Code 2.1.358, 1 run each) | Before | After | Difference |
|---|--:|--:|--:|
| Empty git folder | 35,324 | 29,200 | -6,124 |
| Helm worktree, without the Helm prompt | 36,233 | 30,190 | -6,043 |

- **Cut 5 does not work as written.** The skill list has a fixed budget (1% of the context window) and it is full. When a skill group goes away, other descriptions use most of the space. Turning off Token Optimizer saved 0 tokens. The budget is the setting that saves tokens.
- **Cost of the smaller budget:** 42 of 125 skills keep a description. The other 83 show only their name. Claude can miss one when nobody names it.
- **Kept:** `rea` (~900 tokens), `render` (~300) and `anthropic-skills` (~70 after the budget change), all by the user's choice.
- **Checked after the change:** `/seldon:seldon` starts, a private deploy skill still works, and the Token Optimizer hooks run.
- **Call counts:** I found 0 `rea` and 0 `render` calls in the last 30 days, not 11 and 70. The last `render` call was on 2026-11-16.
- **Real Helm workers, measured 2026-12-24:** the first requests of 2 dispatched workers were 49,740 tokens (Opus, low effort) and 49,956 tokens (Opus, medium effort), task text included. The baseline is 65,694 (Sonnet worker, before that day's cuts), so the start is about 15,800 tokens (24%) smaller. The baseline is from another model, so the gap is not from the cuts alone.

Undo commands, all measurements and sources: `~/helm-start-cuts-2/CHANGES.md`.
