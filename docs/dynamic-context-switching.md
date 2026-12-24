# Dynamic context switching

Research date: 2026-12-23. Research only. Nothing was built.

## Answer

**Drop the idea. Do not build it and do not start a spike.**

- A change to old context makes the API write the rest of the conversation to the cache again. For the models that Helm uses, a 1-hour cache write costs 40 times a cache read.
- I replayed 1 month of real Helm sessions. A rule that clears old tool results at 100,000 tokens lost money in 182 of the 183 sessions where it applied.
- With perfect knowledge of the future, 1 clear per session saves about $3 of $753. If my token estimate is 2 times too low, it saves about $9.
- The one variant that saves money is a compaction just before the cache expires. It saves about 3% of the spend, and it replaces the history with a summary.
- The parts of the idea that work are already in use: sub-agents, new workers per task, and output that is cut before it enters the context.

The section "What would change this answer" gives the conditions to look at it again.

## 1. The idea and its variants

Today an agent's context only grows. At a limit, Claude Code replaces the history with a summary (compaction). Dynamic context switching means that Helm or the model changes the context earlier, while the agent works.

| | Variant | What changes |
|---|---|---|
| A | Cut at entry | A large tool result is made short before the model sees it. Old context does not change. |
| B | Rule-based clearing | A rule removes old tool results from the history. |
| C | Model-pruned history | The model edits its own history. |
| D | Timed compaction | A summary replaces the history at a chosen time, not at the limit. |
| E | Context per subtask | Each subtask gets its own context. Only its result comes back. |
| F | Memory paging | Facts move to files. The agent reads them back when it needs them. |
| G | Swapped working set | Tools, rules or files are loaded and unloaded for each part of the work. |

## 2. Prior work

The research agent or I opened each source below. "Abstract" means that only the abstract page was read.

| Source | Variant | What it found | Limit for Helm |
|---|---|---|---|
| [Freehand](https://arxiv.org/abs/2612.02442), Microsoft ([full text](https://arxiv.org/html/2612.02442), [code](https://github.com/microsoft/FreeHand)) | C | The history is a file, `transcript.json`, that the model can edit with the shell. Freehand scored 5.1 points more than the first-party harnesses, at 45% lower cost. In the ablation, removal of self-pruning raised the cost and did not change the accuracy. | The 45% is for the whole harness, not for pruning only. Models left the history alone in 97.8% to 99.8% of short tasks. With lower-tier models the first-party harness won: Claude Code 41.6%, Freehand 34.9% with Sonnet 5.5 (README). |
| [Freehand vs Claude Code](https://strebkov.dev/posts/freehand-vs-claude-code/), independent test, 2 bugs, 12 runs | C | Both fixed all bugs. Freehand cost 16% more. $6.68 of its $22.21 paid for cache that expired during waits. | The author looked at 6 runs for history edits and found 0. So this test says nothing about the value of pruning. |
| [SelfCompact](https://arxiv.org/abs/2606.23525) | C, D | The model decides when to compact, with a short rubric. Cost per question was 30% to 70% lower. | The tests are math and search, not coding. |
| [The Complexity Trap](https://arxiv.org/abs/2508.21433) | B, D | Masking of old tool output halved the cost of the raw agent. It matched the solve rate of LLM summaries. | SWE-agent on SWE-bench Verified. Its prices and prompts are not Helm's. |
| [Context management](https://claude.com/blog/context-management), Anthropic | B, F | Context editing alone gave +29% on an internal search test. With the memory tool it gave +39%. Tokens fell by 84% in a 100-turn web search test. | Internal tests of search work. |
| [MemGPT](https://arxiv.org/abs/2310.08560) (abstract) | F | The model moves data between a fast and a slow memory, like an operating system. | I found no numbers in the abstract. |
| [Pensieve / StateLM](https://arxiv.org/abs/2602.12108) (abstract) | C, F | Models trained to prune and take notes did better on long inputs. | It needs a trained model. |
| [Context rot](https://www.trychroma.com/research/context-rot), Chroma | reason | 18 models became less reliable as the input grew. | It does not test long coding sessions. |
| [Manus](https://manus.im/blog/Context-Engineering-for-AI-Agents-Lessons-from-Building-Manus) | against B, G | It advises an append-only context and a stable prefix. It calls the cache hit rate the most important metric. | One company's experience. |

**SLEEP.** The project brief (`.planning/seldon/brief.md`) names a "Google SLEEP framework". The probable source is [Language Models Need Sleep](https://arxiv.org/abs/2606.03979). I infer this. The pages show google.com and cornell.edu contact addresses, and only secondary news uses the name "SLEEP framework". The method changes model weights in an offline phase. It does not edit a running context, so it supports the sleep job and not this idea.

**SIM.** [arXiv 2611.18856](https://arxiv.org/abs/2611.18856) is "Self-Improvement Memory Enables Continual Recursive Self-Improvement" (abstract). SIM is a memory for the harness optimizer, "rather than the task-solving policy". It groups edits by problem and records the predicted and observed results. It gave +2.36 points in coding. It also does not edit a running context. It supports Helm's prediction records and failure memory.

## 3. What Claude Code and Helm allow today

Helm starts each session with `claude -p --input-format stream-json --output-format stream-json` (`orchestration/launch-claude.sh:496`). An inbox file feeds it, and it writes an out log.

**I found no documented hook, control request or setting that removes one old message from a running session.**

| Method | What it allows | Source |
|---|---|---|
| Hooks: add | `additionalContext` adds text at the current point. The limit is 10,000 characters. | [Hooks](https://code.claude.com/docs/en/hooks) |
| Hooks: cut | `updatedToolOutput` in PostToolUse replaces a result before the model sees it (variant A). | [Hooks](https://code.claude.com/docs/en/hooks) |
| Hooks: compaction | PreCompact can block a compaction or give instructions for the summary. | [Hooks](https://code.claude.com/docs/en/hooks) |
| `/compact` | The Agent SDK docs show it as a prompt string. I did not test it through Helm's inbox. | [SDK commands](https://code.claude.com/docs/en/agent-sdk/slash-commands) |
| Compaction limit | `autoCompactWindow`, `CLAUDE_CODE_AUTO_COMPACT_WINDOW` and `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE` set the limit. | [Env vars](https://code.claude.com/docs/en/env-vars) |
| Idle compaction | Claude Code compacts a large idle conversation before the cache expires. The docs list only interactive terminal, VS Code and desktop app sessions. Helm's `-p` sessions are not in the list. | [Settings](https://code.claude.com/docs/en/settings-reference#idlecompaction) |
| Resume at a message | `resumeSessionAt` cuts the end of the history. The part that stays is still cached. Helm uses it for rewind (`Sources/Helm/ProjectLauncher.swift:100`). | [SDK](https://code.claude.com/docs/en/agent-sdk/typescript), [Caching](https://code.claude.com/docs/en/prompt-caching) |
| Fork | A copy with the same prefix. It can read the parent's cache. Helm uses `--fork-session` for `/btw` (`Sources/Helm/BtwAnswer.swift:25`). | [Sessions](https://code.claude.com/docs/en/sessions), [Caching](https://code.claude.com/docs/en/prompt-caching) |
| Sub-agents | Each one has its own context and cache. The parent's prefix does not change. | [Caching](https://code.claude.com/docs/en/prompt-caching) |
| Control requests | The SDK has `getContextUsage`, `setModel`, `setMcpServers` and `rewindFiles`. `rewindFiles` restores files, not messages. Helm permits a closed list (`Sources/Helm/ControlLineWriter.swift:6`). No request in that list edits history. | [SDK](https://code.claude.com/docs/en/agent-sdk/typescript) |
| API context editing | `clear_tool_uses_20250919` clears old tool results on the server (variant B). It is a beta API parameter. I found no Claude Code setting that turns it on. | [API docs](https://platform.claude.com/docs/en/build-with-claude/context-editing) |

Unverified:

- The Freehand paper says that Claude Code clears old tool results itself (its audit table). I did not find this in the Claude Code docs that I read.
- Whether "Summarize up to here" from the `/rewind` menu works in `-p` mode.
- Whether a session still resumes after someone edits its transcript file. The docs permit a resume from a file path. They do not say that a changed file is supported. This is the only route to variant C without a new harness.

## 4. What the cache does to the cost

The cache matches from the start of the request. A change at one point makes all text after it a new write ([docs](https://platform.claude.com/docs/en/build-with-claude/prompt-caching)).

| Price per million tokens | Cache read | 5-minute write | 1-hour write | Output |
|---|---|---|---|---|
| Opus 5.6 | $0.20 | $5 | $8 | $20 |
| Sonnet 5.6 | $0.10 | $2.50 | $4 | $10 |

These prices are in `orchestration/price-table.json`, and they match the [pricing page](https://platform.claude.com/docs/en/about-claude/pricing).

A clear removes D tokens and forces a new write of the S tokens after them. It pays back only after this number of requests:

```
1-hour cache: requests = 39 x S / D
5-minute cache: requests = 24 x S / D
```

A clear is good when D is large and S is small. That is a large result that the model drops at once. It is bad when the old results are small and much text follows them. Helm has the second case.

### Real Helm sessions

I read the local transcripts of 212 Helm sessions from 2026-11-24 to 2026-12-23. The total is about $753 at list price. The count excludes sub-agents and sessions with fewer than 5 requests.

| Median | Opus workers (15) | Sonnet workers (167) | Opus dashboards (29) |
|---|---|---|---|
| Requests | 62 | 28 | 113 |
| Context at the first request | 132,922 | 129,189 | 125,869 |
| Largest context | 253,358 | 174,293 | 246,779 |
| Tool results, share of the largest context (estimate) | 14% | 6% | 7% |

1 Sonnet dashboard is not in this table. Three facts explain the result:

1. The start of the context is the largest part. The text of the first request is 72% of all context tokens in workers and 60% in dashboards. Pruning of the history cannot touch it.
2. Old tool results are a small part.
3. The median session ends before a clear pays back.

### Worked example

This is a real Opus worker with a median number of requests (session `0c46b3b8`). It had 58 requests and cost $4.96. At request 29 its context was 200,427 tokens. 133,751 of these came from the first request. Old tool results were about 5,280.

| Change at request 29 | Extra cost | Saving in the last 29 requests | Result |
|---|---|---|---|
| Clear old tool results | 61,396 tokens x $7.80 = $0.48 | 5,280 x $0.20 x 29 = $0.03 | **$0.45 more** |
| Compact | read $0.04 + summary $0.20 + new write $0.60 = $0.84 | 51,662 x $0.20 x 29 = $0.30 | **$0.54 more** |
| Clear, but after the cache expired | $0 | 5,280 x $8 = $0.04, then $0.03 | **$0.07 less** |

The compaction row uses the medians of 27 real compactions. The next request had 148,765 tokens, and 76,962 of them were a new write. The summary size of 10,000 output tokens is my assumption. A compaction at this point pays back after about 82 requests.

### Replay of all sessions

| Policy | Result |
|---|---|
| Clear old results once at 100,000 tokens | Costs $12.54 more. 1 of 183 sessions wins. With the 2x estimate, 3 of 182 win. |
| Clear once at 200,000 tokens | Costs $12.70 more. 2 of 57 sessions win. |
| Clear once at the best possible time (not possible in practice) | Saves $3.37, or $9.33 with the 2x estimate |
| Compact at 55 minutes idle, above 180,000 tokens | Saves about $25 before waste. Compactions of sessions that never continue cost about $4 of that for dashboards. |

Limits of the replay:

- Token counts for tool results are characters divided by 4. I ran it again with 2 times that size.
- The replay does not count work to read a cleared file again. That makes the real result worse for clearing.
- The first 3 policies skip sessions that had a compaction.
- The replay measures cost only. It does not measure the quality of the work.

Expired caches do cost money. Dashboards had 35 gaps over about 1 hour. The new writes cost $58 of $407. Idle compaction gets back only a part, because the first 126,000 tokens stay.

## 5. The variants compared

| Variant | Benefit | Cost and cache effect | Effort in Helm | Risk |
|---|---|---|---|---|
| A. Cut at entry | Real. The text never enters the cache. | None. The prefix stays the same. | Small. Hooks on this machine already do it. | The cut can hide a needed line. The agent then reads again. |
| B. Rule-based clearing | Small. Old results are 6% to 14%. | New write of all later text. A loss in the replay. | Large. It needs a proxy that changes API requests. | The agent loses evidence. A proxy is one more part that can fail. |
| C. Model-pruned history | Good in Freehand on long tasks. | The same new write as B, at times the model chooses. | Very large. It needs a new harness or edits to transcript files. | Unsupported file edits. Worse results with lower-tier models, and most Helm workers use Sonnet. |
| D. Timed compaction | About 3% of spend at the idle edge. | New write of about 77,000 tokens each time. A loss if it runs in the middle of work. | Small. A timer sends `/compact`. | The summary can lose a user decision in the dashboard. |
| E. Context per subtask | Real. Large reads stay out of the parent. | The parent's cache stays. Each new worker pays for its own start, about 130,000 tokens. | None. Workers and sub-agents do this today. | The short result can leave out a detail. |
| F. Memory paging | Useful between sessions. | Safe when facts are added at the end. Removal has the cost of B. | None for reads. Terminus and memory files exist. | The agent does not know what it forgot. |
| G. Swapped working set | A smaller start would save the most. A swap during the run does not. | A tool change makes the whole cache invalid. | Medium | A missing tool or rule at the wrong time. |

## 6. Links to Helm's v2.0.0 parts

| Variant | Meter | Budget | Failure memory | Sleep job |
|---|---|---|---|---|
| A | Shows a smaller context | Spends less of the cap | None | Its source, the out log, can hold less text |
| B | Could be the trigger. It must also show the new writes. | A clear can push a worker over its cap | A cleared error could repeat. The record must exist first. | None |
| C | The model must see the meter, as in Freehand | Same as B | Same as B | None |
| D | Could be the trigger, with an idle clock | The compaction itself needs room in the cap | Errors must be in the log before the summary | Could save the facts that the summary drops |
| E | Has a figure per worker already | Has a cap per worker already | Goes into the first message of a new worker | Reads each ended session |
| F | None | Small reads | It is already a form of this variant | It writes the notes that are paged in |
| G | Would show the size of the start | A smaller start leaves more of the cap | None | None |

The code for these parts:

- Meter: `Sources/Helm/SessionStatusFold.swift` (context percent), `Sources/Helm/SessionSpendFold.swift` and `orchestration/lib/session-spend.js` (cost).
- Budget: `orchestration/lib/session-cap.sh` and `orchestration/hooks/worker-cap.sh`. The hook adds its note with `additionalContext`, so it does not break the cache.
- Failure memory: `orchestration/lib/failure-log.sh`, `failure-groups.js` and `failure-section.js`. The last one adds at most 1,500 characters by default to a worker's first message.
- Sleep job: `orchestration/lib/sleep-job.sh`. It reads ended sessions, so it never changes a running context.

These parts change what goes into the **next** context. That is the cheap place to make a change, because no cache exists yet.

## 7. Recommendation

**Drop the idea.** The cost case fails on Helm's own sessions. The quality case has no evidence from Helm.

I do not recommend a spike for idle compaction. The replay already gives its result: about 3% of spend, with a risk to user decisions in the dashboard.

### What would change this answer

Look at the idea again if one of these occurs:

- Claude Code adds a supported way to clear old tool results in `-p` sessions, or adds idle compaction there.
- Helm's bench shows that workers with more than 200,000 tokens fail more often than workers with less.
- The start of the context becomes small, for example under 40,000 tokens. History is then the main cost.
- The price of a cache write falls near the price of a cache read.

### A separate finding

The start of the context is the real cost. Its reads and writes are about 57% of worker spend and 50% of dashboard spend. It holds the system prompt, tools, rules, memory index, hook text and task. To make it smaller is a different task from this one, and it has no backlog item from me. The user can decide if it is worth one.

## 8. How the numbers were made

A throwaway script read `~/.claude/projects/<project>*/*.jsonl`. It kept main-thread requests, counted each message id once, and priced the `usage` fields with the table in section 4. It is not in the repository. Figures can move by a session or two, because some sessions were live during the runs.

A cache break is a request that read less than 80% of the previous context, while its own context was still over 80% of it. Compactions and model changes are not counted as breaks.
