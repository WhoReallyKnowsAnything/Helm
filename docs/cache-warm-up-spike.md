# Cache warm-up spike

Test date: 2026-12-24. Claude Code 2.1.358, model `opus[1m]` (`claude-opus-5-6`). Prices: `orchestration/price-table.json`. Spike only. No app feature was built.

## Answer

**Build it, for main chats only. Do not use the `/btw` flags.**

- A forked warm-up renews the 1-hour cache of the parent. 70 minutes after its last message, the warmed parent read 58,450 tokens from cache and wrote 0.
- The control parent had the same idle time and no warm-up. It read 11,221 tokens and wrote 47,222 again.
- The warm-up cost $0.022. It saved $0.368 on the next message. The net saving was $0.347.
- The warm-up added nothing to the parent's history.

The condition: the warm-up must use the parent's launch flags. With the `/btw` flags, one fork cost $0.456.

## Results

| Time | Step | Cache read | 1-hour write | Cost |
|---|---|---|---|---|
| 08:48 | First message, warm parent | 11,221 | 47,153 | $0.380 |
| 08:48 | First message, control | 11,221 | 47,146 | $0.380 |
| 08:58 | Second message, warm parent | 58,374 | 24 | $0.012 |
| 08:58 | Second message, control | 58,367 | 24 | $0.012 |
| 08:58 | Fork with the `/btw` flags | 58,398 | 55,526 | $0.456 |
| 08:59 | Fork with the parent's flags | 58,424 | 388 | $0.015 |
| 08:59 | Fork with the parent's flags and plan mode | 58,424 | 1,225 | $0.022 |
| 08:59 | Third message, warm parent (idle time starts) | 58,424 | 0 | $0.012 |
| 08:59 | Third message, control (idle time starts) | 58,391 | 26 | $0.012 |
| 09:54:59 | **Warm-up** (55 minutes idle) | 58,424 | 1,250 | **$0.022** |
| 10:10:03 | **Final message, warm parent** (70 minutes idle) | **58,450** | **0** | **$0.012** |
| 10:10:06 | **Final message, control** (70 minutes idle) | **11,221** | **47,222** | **$0.380** |

All 5-minute write counts were 0. Every request had 2 to 4 uncached input tokens and 4 output tokens.

The parent log was 531,007 bytes before and after the warm-up, with identical content. The same was true for the 3 earlier forks.

## Method

Both parents ran as live processes, as a Helm chat does, in a throwaway clone of this repository. Neither was a real chat.

Parent command (flags copied from `orchestration/launch-claude.sh` and from a running main chat):

```bash
tail -n +1 -f <inbox> | claude -p --input-format stream-json --output-format stream-json \
  --verbose --include-partial-messages --replay-user-messages \
  --name warmup-spike-<warm|ctl> --model 'opus[1m]' --permission-prompt-tool stdio \
  --append-system-prompt-file "$HOME/Library/Application Support/Helm/orchestration/prompts/task-drafting-mode.md" \
  --append-system-prompt "Test run id <unique per session>. Helm Notion config. ..." \
  --settings '{"env":{"CLAUDE_CODE_EXPERIMENTAL_CODE_MODE":"1"},"hooks":{...orchestrator-clear.sh...}}' \
  --session-id <uuid>
```

Environment: `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1 CLAUDE_IN_TMUX=1 TERM=xterm-256color`. The test removed the other `CLAUDE*`, `ANTHROPIC*` and `ENABLE_*` variables of the test worker. `~/.claude/settings.json` applied as usual.

Warm-up command (same folder, same environment):

```bash
claude -p --resume <parent-id> --fork-session --output-format json \
  --verbose --name warmup-spike-warm --model 'opus[1m]' --permission-prompt-tool stdio \
  --append-system-prompt-file <same> --append-system-prompt <same> --settings <same> \
  --permission-mode plan --no-session-persistence \
  'Reply with the single word OK. Do not use any tools.' < /dev/null
```

The `/btw` fork: `claude -p --resume <parent-id> --fork-session --output-format json --permission-mode plan <message>`, without the parent's environment variables.

Every message to a parent was `Reply with the single word OK. Do not use any tools.`

## Why the `/btw` flags cost more

The `/btw` fork did not miss the cache. It read the whole parent prefix. Plan mode was not the cause.

Its tool set differed from the parent's. Claude Code kept the old prefix and added the new tool definitions at the end of the conversation (`tool_addition` blocks). That added 55,526 tokens to the write.

The test did not find which single flag or variable changes the tool set. The candidates are `--permission-prompt-tool stdio` and the agent teams variable. It does not matter for a build if the warm-up copies all the parent's flags.

## Limits

- 1 warm parent and 1 control. No repeat.
- The test prefix was 58,000 tokens. A real chat is larger, so the warm-up and the saving both grow with it.
- Both parents shared the first 11,221 tokens (tools and base prompt). Other sessions on this Mac also renew that part.
- The test did not try a second warm-up, or a parent that was restarted between the messages.
- The 09:54 warm-up used `--no-session-persistence`. It worked, and it leaves no fork file in the resume list.
- Hooks run in the fork (session start, stop). A build must check that they have no unwanted effect.
- The result depends on how Claude Code 2.1.358 builds requests. Test again after an upgrade.
- The month estimate (net $27.50 in main chats) comes from the replay in the task. This spike did not check it.

## For the build task

1. Start the warm-up with the same flags and environment as the parent. Today `orchestration/launch-claude.sh` builds them, and the app does not have them.
2. Send 1 warm-up after 55 minutes idle. Send 2 at most.
3. Do not send it when the session is busy or waits on an approval card.
4. Read the cache counts of each warm-up. Stop if it writes much more than it did here.
5. Leave workers out.

## Build result

Live test on 2026-12-24 with the built code, real tmux sessions, real time and Claude Code 2.1.358. Both chats ran in throwaway projects and started through `launch-claude.sh`. Their prefix was about 130,000 tokens. The control had no stored launch flags, so Helm sent it nothing.

| Time (UTC) | Step | Cache read | 1-hour write | Cost |
|---|---|---|---|---|
| 10:30 | `/btw` with the chat's flags | 130,297 | 1,688 | $0.040 |
| 10:30 | `/btw` with the old flags | 130,320 | 54,720 | $0.464 |
| 10:31:13 | Last message in both chats (idle time starts) | | | |
| 11:26:23 | **Warm-up** by Helm (55 minutes idle) | 131,430 | 1,662 | not recorded |
| 11:41:21 | **Next message, warm chat** (70 minutes idle) | **131,454** | **614** | **$0.031** |
| 11:41:26 | **Next message, control** (70 minutes idle) | **11,221** | **119,336** | **$0.957** |

Helm sent 1 warm-up in the 70 minutes. The transcript and the out log of the warm chat were identical before and after it, and it left no transcript of its own.

How it works:

- `launch-claude.sh` stores the chat's flags and variables in `fork-launch/<SHA-256 of the out log path>` in Helm's support folder. It holds no value from the user's environment. It is not in the project folder, because a worker could change it there.
- The warm-up (`WarmUp.swift`) and `/btw` (`BtwAnswer.swift`) both read it through `ForkLaunch.swift`.
- Forks add `--permission-mode plan --permission-prompts none --no-session-persistence`. Claude denies a permission request at once, so a fork cannot wait for an answer.
- Forks leave out `--name`, so no peer message can go to a fork. They also leave out `--remote-control`. Neither `--name`, the full model name nor `--effort` changed the cache read in a separate test.
- The user's hooks run in the forks. With them on, a fork read the full cache and saved no transcript.
- A warm-up that writes more than 20,000 tokens is logged (subsystem `Helm`, category `warm-up`) and stops warm-ups for that session.
- Helm sends none after 59 idle minutes, for example after the Mac slept, or when the model changed since the last turn.

Limits:

- A chat that was already running needs 1 restart before it has stored flags. Until then it gets no warm-up, and its `/btw` uses the old flags. A worker's `/btw` also uses the old flags.
- Any completed turn starts a new idle period, also a turn that a peer message started.
- The live test used the first build, which kept the file beside the log. The move to the support folder came after it. Unit and shell tests cover the move.
- Remote Control and Chrome chats were not tested live.
