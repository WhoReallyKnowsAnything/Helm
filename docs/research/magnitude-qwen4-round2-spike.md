# Spike round 2: Qwen4-35B-A3B on Magnitude, pinned, trimmed tools
Date: 2026-12-17. Machine: MacBook Pro, Apple M5 Max, 36 GiB unified memory, macOS 27. Magnitude CLI 0.3.37, pinned. Follows [magnitude-qwen4-10gb-spike.md](magnitude-qwen4-10gb-spike.md) (round 1). Measurement, not design.

## Verdict: INCONCLUSIVE (usable at 64K context, not at 96K or 128K)
A trimmed Claude Code worker (6 tools) runs a small real coding task through the model under `--ram-max 10GiB`. It passed 6 of 6 runs at 64K context with no unload. The grammar error is gone. But the model does not stay loaded at 96K or 128K context. The brief wanted 96K or more. One small task is also too little proof of a "useful" worker.

| Item | Result |
|---|---|
| Pin | `magnitude update pin 0.3.37`. Version stayed 0.3.37 (pinned) after 5 server restarts |
| Memory setting | `--ram-max 10GiB --ram-reserve 4GiB` is stored again at the end. Reserve 4 GiB loads at 64K. It did NOT load at 96K (see below), so 96K and 128K runs used reserve 2 GiB |
| 96K load (reserve 2 GiB) | Loaded, Streamed (35% experts in RAM, 5.6 GB). Worker process 10,746 MiB RSS, all Magnitude processes 11.5 GiB steady |
| 128K load (reserve 2 GiB) | Loaded. First 31K-token cold prefill triggered `Unloaded(MemoryPressure)` |
| 96K, large prefill | 31K tokens: 26.5 s, fine. 58K tokens: unloaded (request hung until killed) |
| 64K load (reserve 4 GiB and 2 GiB) | Loaded, Streamed (54% ceiling, 5.7 GB). Worker process 10,776 MiB. 42K-token cold prefill: 36 s, no unload |
| Trimmed request size | 4,953 tokens on turn 1, 6.0 to 6.6K by the last turn (6 tools, no CLAUDE.md, no hooks, no skills) |
| Grammar error (limit 50000) | Gone with 6 tools. Not re-tested at 15 to 47 tools |
| macOS pressure and swap | `kern.memorystatus_vm_pressure_level` stayed 1 (normal). Swap 0 always. Lowest "free percentage" 32% |

## Memory notes
- Sampled every 2 s: RSS of processes under `~/.magnitude`, `memory_pressure`, `vm.swapusage`. The first 96K sample also counted my own Claude worker (name contained "magnitude"), so its 12,114 MiB peak is about 1.8 GiB too high. I fixed the filter after that.
- Peak all-Magnitude RSS: 128K 10,753 MiB (sampled after load), 64K 12,852 MiB (load plus 42K prefill) and 12,624 MiB (second 64K session). RSS includes memory-mapped model pages, so it is not Magnitude's own count.
- Every unload (5 over the session, at 96K and 128K only) was Magnitude's own `a real memory shortage ... cause=FloorShort`, over by only 39 to 170 MB, while macOS showed no pressure. The worker already sits at 10.7 to 11 GiB RSS against a 10 GiB cap, so any growth (prompt cache, a bigger prefill, a larger KV cache) tips it over. Smaller context leaves more room, so 64K held.
- With reserve 4 GiB at 96K the load failed twice ("needs 6.1 GB, 2.9 GB available", then `Stopped because your computer ran low on memory`). That was with Football Manager 27 (3.6 GB), Notion, Discord and Headroom open. Reserve 2 GiB loaded at the same moment. 64K at reserve 4 GiB loaded with Football Manager still open.

## Worker runs
Task: scratch git repo, `sum_to(n)` returns `sum(range(1, n))` (off by one), 3 unit tests (2 fail). Prompt: run `python3 -m unittest -v`, fix `sumrange.py`, not the test. Command:
`claude -p --settings ~/.config/helm-magnitude/claude-settings.json --setting-sources project --strict-mcp-config --mcp-config <{"mcpServers":{}}> --disable-slash-commands --tools "Read,Edit,Write,Bash,Grep,Glob" --permission-mode dontAsk --allowedTools "...python3/ls/cat/git diff/git status..."` with `CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 CLAUDE_CODE_DISABLE_AUTO_MEMORY=1`.

| Run | Context, reserve | Wall | Turns | Test after edit | Note |
|---|---|---|---|---|---|
| 1 | 64K, 2 GiB | 27 s | 7 | pass | |
| 2 | 64K, 2 GiB | 20 s | 6 | pass | |
| 3 | 64K, 2 GiB | 21 s | 7 | pass | |
| 4 | 96K, 2 GiB | 34 s | 7 | pass | first run after a fresh load |
| 5 | 96K, 2 GiB | 43 s | 7 | pass | |
| 6 | 96K, 2 GiB | killed at 240 s | n/a | n/a | `Unloaded(MemoryPressure)`, request hung |
| 7 | 64K, 4 GiB | 26 s | 7 | pass | |
| 8 | 64K, 4 GiB | 21 s | 6 | pass | |
| 9 | 64K, 4 GiB | 23 s | 7 | pass | |

- Every edit was the same fix: `range(1, n + 1)`. No tool-call errors. The only error results were the expected exit 1 from the first, failing test run.
- A first attempt at 96K (run 0) used a bad prompt (a stray `.` after the command). The model looped for 15 turns and then the model unloaded (FloorShort 170 MB over). It is not counted.
- After an unload the server does not reload. Requests hang until the client times out. Magnitude status still reads "Ready".

## What a Helm route would need
1. Context 64K, not 96K. Pin 0.3.37 and check the version before each use.
2. A trimmed tool list: about 6 built-ins, no MCP tools, no user hooks or CLAUDE.md. Helm's usual worker prompt is about 40K tokens (Ergo spike). A 42K cold prefill worked at 64K, but that leaves about 22K for the task. A real route needs to measure with Helm's real prompt.
3. Compaction set well under 64K. Claude Code treats the unknown model as a 1M window. I did not find or test the setting for this.
4. Health check and a client timeout, because an unloaded model hangs requests and reports Ready. A watchdog should restart `magnitude serve` and reload on a `MemoryPressure` stop.
5. Do not run beside other heavy apps on a 36 GiB Mac. The 10 GiB cap is Magnitude's own accounting, and its floor check fails with only 39 to 170 MB of overshoot.
6. Not measured: code quality of the 2-bit quant on real tasks (one 3-line fix only), IQ3_XXS quant, 15 to 47 tools, Magnitude's documented `/proxies/claude-code` gateway.

## Next
Not invalidated, so the LookAtMyQuant fallback spike is optional. Before building a route: run the 6-task Ergo bench at 64K with the trimmed tools, then repeat 96K with the same prompt to see if the unload is a one-off.

## Cleanup state
- Server stopped by PID. No `magnitude` processes. Port 10100 closed. Free memory back to 64%. Swap 0.
- Left in place: CLI in `~/.magnitude` (pinned 0.3.37), the 36.8 GB model, `~/.config/helm-magnitude/claude-settings.json`. Magnitude's stored settings: `--ram-max 10GiB --ram-reserve 4GiB`, model context 64K (was 128K).
- md5 of `~/.claude/settings.json`, `~/.claude/settings.local.json` and the two project `.claude/settings*.json` files matched before and after. Magnitude Connect was not run. Nothing under `orchestration/` changed.
- Scratch files (sampler, run logs, request captures) are in `/tmp/mag-r2`. The scratch repos were removed from the worktree.
